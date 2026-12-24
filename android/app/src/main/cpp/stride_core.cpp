// Stride native real-time core: C++20 / ARM64 NEON / single cache-line-aligned shared telemetry block.
// Zero heap allocations on the hot path. All state lives in one alignas(64) block shared with Dart FFI.
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>

#if defined(__aarch64__) || defined(_M_ARM64)
#include <arm_neon.h>
#define STRIDE_NEON 1
#endif

#define STRIDE_API extern "C" __attribute__((visibility("default")))

namespace {

constexpr int kMaxRunners = 50;
constexpr int kFloats = 320;  // 1280 B = 20 cache lines
constexpr int kInts = 128;    //  512 B =  8 cache lines
constexpr int kBlockBytes = (kFloats + kInts) * 4;
constexpr int32_t kMagic = 0x53545244;  // "STRD"

// Float slot indices (shared contract with lib/native_core.dart).
enum F : int {
  F_ELAPSED = 0,
  F_DISTANCE = 1,
  F_SPEED = 2,
  F_INCLINE = 3,
  F_KCAL = 4,
  F_ELEVATION = 5,
  F_STEPS = 6,
  F_MAX_SPEED = 7,
  F_TARGET_SPEED = 8,
  F_TARGET_INCLINE = 9,
  F_HR = 10,
  F_HR_FILTERED = 11,
  F_AVG_HR = 12,
  F_PACE = 13,
  F_HR_TREND = 14,
  F_COACH_SPEED = 15,
  F_RACE_DISTANCE = 16,
  F_RACE_SPEED = 17,
  F_USER_PLACE = 18,
  F_TOTAL_RUNNERS = 19,
  F_KCAL_PER_SEC = 20,
  F_STRIDE_LENGTH = 21,
  F_MLP_HR_PRED = 22,
  F_MLP_COACH_SPEED = 23,
  F_BYTECODE_SPEED = 24,
  F_BYTECODE_INCLINE = 25,
  F_HR_ZONE = 26,
  F_PROGRESS = 27,
  F_PARAM0 = 28,  // hrMin / ceiling / segmentStart
  F_PARAM1 = 29,  // hrMax / minSpeed / segmentEnd
  F_PARAM2 = 30,  // minSpeed / maxSpeed / segmentFrac
  F_PARAM3 = 31,  // maxSpeed / weightKg / unused
  F_RUNNER_DIST = 32,   // 50 floats, 16B aligned
  F_RUNNER_SPEED = 82,  // 50 floats, 16B aligned
  F_RUNNER_BASE = 132,  // 50 floats, 16B aligned
  F_RUNNER_PHASE = 182, // 50 floats, 16B aligned
  F_RUNNER_AMP = 232,   // 50 floats, 16B aligned
  F_HR_RING = 282,      // 4 floats, 16B aligned
};

// Int32 slot indices.
enum I : int {
  I_REVISION = 0,
  I_STATE = 1,
  I_FLAGS = 2,
  I_HR_ZONE = 3,
  I_USER_PLACE = 4,
  I_TOTAL_RUNNERS = 5,
  I_BYTECODE_RESULT = 6,
  I_JUST_OVERTOOK = 7,
  I_TICKS = 8,
  I_MAGIC = 9,
  I_BYTECODE_HALT = 10,
  I_RUNNER_IS_GHOST = 16,  // 50 ints
  I_RUNNER_PLACE = 66,     // 50 ints
};

struct alignas(64) SharedTelemetryBlock {
  float f[kFloats];
  int32_t i[kInts];
};
static_assert(sizeof(SharedTelemetryBlock) == kBlockBytes, "block size contract");
static_assert(offsetof(SharedTelemetryBlock, f) == 0, "float lane at 0");
static_assert(offsetof(SharedTelemetryBlock, i) == kFloats * 4, "int lane aligned");
static_assert(kBlockBytes % 64 == 0, "cache line multiple");

// Bytecode opcodes (uint8_t stream, fixed 32-slot float stack, bounded 256 ops).
enum Op : uint8_t {
  OP_HALT = 0,
  OP_PUSH = 1,    // + 4 bytes IEEE-754 float (little endian)
  OP_LOAD = 2,    // + 1 byte float-slot index
  OP_STORE = 3,   // + 1 byte float-slot index
  OP_ADD = 4,
  OP_SUB = 5,
  OP_MUL = 6,
  OP_DIV = 7,
  OP_MIN = 8,
  OP_MAX = 9,
  OP_CLAMP = 10,  // stack: value, lo, hi -> clamped
  OP_LT = 11,
  OP_GT = 12,
  OP_JMP = 13,    // + 1 byte absolute offset
  OP_JZ = 14,     // + 1 byte absolute offset, pops condition
  OP_DUP = 15,
  OP_ABS = 16,
  OP_NEG = 17,
};

// Micro-MLP: 6 -> 8 (ReLU) -> 2 (linear). Weights arecompile-time constants.
constexpr int kMlpIn = 6;
constexpr int kMlpHidden = 8;
constexpr int kMlpOut = 2;
alignas(16) constexpr float kW1[kMlpHidden][8] = {
    {0.18f, -0.22f, 0.31f, 0.09f, -0.14f, 0.27f, 0.0f, 0.0f},
    {-0.11f, 0.34f, -0.18f, 0.25f, 0.12f, -0.09f, 0.0f, 0.0f},
    {0.29f, 0.06f, -0.31f, 0.17f, -0.24f, 0.08f, 0.0f, 0.0f},
    {-0.26f, 0.15f, 0.22f, -0.12f, 0.33f, -0.17f, 0.0f, 0.0f},
    {0.07f, -0.29f, 0.14f, 0.36f, -0.08f, 0.21f, 0.0f, 0.0f},
    {0.24f, 0.19f, -0.07f, -0.23f, 0.16f, -0.32f, 0.0f, 0.0f},
    {-0.15f, 0.28f, 0.11f, -0.19f, 0.25f, 0.06f, 0.0f, 0.0f},
    {0.12f, -0.16f, 0.26f, 0.08f, -0.21f, 0.30f, 0.0f, 0.0f},
};
alignas(16) constexpr float kB1[8] = {
    -0.05f, 0.02f, -0.03f, 0.04f, -0.02f, 0.01f, -0.04f, 0.03f};
alignas(16) constexpr float kW2[kMlpOut][8] = {
    {0.21f, -0.17f, 0.28f, 0.11f, -0.23f, 0.19f, -0.14f, 0.25f},
    {-0.12f, 0.31f, -0.19f, 0.24f, 0.16f, -0.27f, 0.22f, -0.09f},
};
alignas(16) constexpr float kB2[2] = {0.0f, 8.5f};
alignas(16) constexpr float kHrWeights[4] = {0.15f, 0.22f, 0.28f, 0.35f};
alignas(16) constexpr float kTwoPi = 6.283185307179586f;
alignas(16) constexpr float kInvTwoPi = 1.0f / kTwoPi;
alignas(16) constexpr float kPi = 3.141592653589793f;

constexpr int kCoachIn = 16;
constexpr int kCoachHidden1 = 24;
constexpr int kCoachHidden2 = 12;
constexpr int kCoachOut = 7;
// BEGIN GENERATED COACH WEIGHTS
constexpr int kCoachWeightsReady = 1;
alignas(16) constexpr float kCoachW1[24][16] = {
    {0.242593184f, 0.357399136f, -0.18921639f, -0.000783981523f, 0.38752988f, 0.186937168f, 0.123171464f, 0.465965956f, 0.148671329f, -0.000601906038f, 0.199303508f, -0.166136339f, 0.0100364629f, 0.170473292f, -0.593415022f, 0.130847752f},
    {0.0105633922f, -0.0218520556f, 0.166383356f, -0.0084779663f, 0.229233742f, -0.258021563f, 0.019209506f, -1.42124581f, 0.00286829844f, 0.00184685457f, -0.00388205843f, -0.00344533729f, 0.0324522555f, -0.00111601269f, -0.000578479317f, 0.208326086f},
    {-0.0387605317f, 0.172444761f, 0.235270187f, -0.0324952044f, -0.00483109755f, -0.343837261f, -1.29571128f, -0.0834870785f, 0.0730381906f, 0.0151793836f, -0.0238132402f, 0.058762785f, 0.103677265f, 0.0200862139f, -1.42043865f, 0.256844074f},
    {0.309590608f, 0.048251681f, 0.0591003522f, -0.0981254429f, -0.330805451f, 0.304968536f, 0.473520607f, -0.0438330993f, 0.230202496f, 0.00550176203f, 0.177306607f, 0.167172596f, -0.0359661952f, 0.150091663f, 0.503831744f, -0.211900815f},
    {-0.324385524f, -0.00301742344f, -0.404527456f, 0.2070712f, 0.440152794f, 0.168046623f, -0.132771447f, -0.0566254519f, -0.0408016518f, 0.000752419117f, 0.121583141f, 0.30571565f, 0.0245236512f, 0.176153094f, 0.369864851f, -0.130565301f},
    {0.238391206f, -0.139065385f, 0.0065698633f, 0.206588313f, -0.0426482558f, 0.259669065f, 0.0206198618f, -0.0223407242f, -0.198323116f, -0.0154683245f, 0.244045794f, 0.350601614f, -0.343383312f, 0.0481238961f, -0.170687854f, 0.269911975f},
    {0.379695475f, -0.105707482f, 0.372922599f, -0.0196852144f, 0.0741873905f, 0.305069774f, 0.107686795f, -0.156017601f, 0.218445033f, 0.146863371f, -0.0915086046f, -0.160239965f, -0.134584665f, -0.02255762f, -0.153588891f, -0.29699415f},
    {-0.263873816f, 0.378349245f, 0.303482264f, -0.0868654773f, -0.245513856f, -0.13678512f, 0.279012352f, 0.36393857f, -0.0657176673f, -0.25368762f, 0.0281528682f, 0.287137955f, 0.00445774663f, -0.0843109488f, 0.0117403287f, 0.264166325f},
    {0.157722786f, -0.0944709629f, 0.110936441f, -0.039624773f, -0.0477684587f, 0.134404898f, -0.239673615f, 0.398997784f, 0.00466517918f, 0.00790880714f, 0.0899989754f, 0.0772465914f, 0.133954793f, -0.0970231146f, -0.63691318f, -0.011414825f},
    {0.0132998461f, -0.115950286f, -0.218435079f, 0.261168689f, 0.12291351f, -0.320091277f, -0.148462415f, -0.265862972f, -0.0558576472f, -0.151649669f, -0.25733009f, 0.302742511f, 0.17952393f, 0.120039903f, 0.00660783704f, -0.181335509f},
    {0.104210556f, -0.0439742394f, -0.194417983f, -0.0127665503f, -0.0654204115f, 0.377350152f, -0.597427249f, 0.628985226f, 0.00357058458f, 0.0104565155f, 0.0146265281f, 0.294961572f, -0.0813115016f, -0.0123033868f, -0.926607072f, 0.107512116f},
    {0.00048316046f, -0.0221434515f, -0.179330736f, -0.00429390278f, 0.0855296254f, -0.0525285192f, -0.0638958067f, -2.16575384f, -0.00630214717f, 0.00952220336f, 0.00521922018f, 0.2070546f, 0.0721423924f, -0.00591026712f, 0.391212493f, -0.0705016628f},
    {0.425192803f, 0.182228059f, 0.205200404f, -0.0719119683f, 0.399882972f, 0.0789342746f, 0.382911921f, -0.0896837041f, -0.0985508934f, -0.0295738056f, -0.0601826794f, -0.281208694f, 0.189559296f, -0.264375359f, -0.0243330803f, 0.336212188f},
    {-0.00497146929f, -0.187824607f, 0.0828419551f, 0.00513787102f, 0.00151408336f, 0.0680790767f, -0.477516323f, 0.53215766f, -0.0399743766f, -0.0204310995f, -0.0130153494f, 0.19666943f, 0.0914506391f, -0.0135488249f, -0.368282259f, 0.169652179f},
    {0.0278027263f, -0.0398630165f, 0.0315612257f, -0.0220392887f, -0.074378103f, 0.0288850497f, 0.494930893f, -0.566984415f, -0.0327671878f, -0.0118611017f, 0.00139985385f, -0.0269642267f, -0.0272970069f, -0.00479280856f, 0.34911117f, -0.0986241922f},
    {0.270088822f, 0.0964938998f, 0.0896506384f, 0.045325458f, 0.197747692f, -0.359914333f, 0.194198444f, -0.228914276f, -0.143669277f, -0.0203306507f, 0.167202771f, -0.0839473531f, 0.0304021332f, 0.362768084f, -0.178927094f, -0.0156171499f},
    {-0.21211195f, -0.0417986326f, -0.175005734f, 0.00419619773f, -0.133978695f, -0.0466224924f, 0.203308612f, -0.287820131f, -0.0827855542f, -0.00254212134f, -0.00556962751f, 0.0441894233f, -0.212396592f, 0.209022179f, 0.456917495f, -0.0872247592f},
    {0.0267573893f, -0.00734258303f, 0.353163987f, -0.0169606674f, -0.105756298f, 0.19895947f, 0.0350763574f, -0.075327687f, -0.034105815f, 0.00507344399f, -0.0308400113f, 0.691485345f, -0.795427442f, 0.00449501397f, -0.0882714316f, -0.233804151f},
    {-0.158864483f, -0.0522640906f, -0.214118153f, -0.0192135051f, -0.0202717837f, 0.0380589403f, -0.641529024f, 0.196682066f, 0.0369159728f, -0.018341884f, 0.0345323421f, 0.12076202f, 0.000444556033f, 0.0414651483f, -0.425413638f, -0.0517446622f},
    {-0.270918727f, -0.0194761511f, -0.0131023275f, -0.00968034845f, -0.057874117f, -0.148969322f, 0.29285109f, -1.22971296f, -0.026473701f, -0.010633803f, 0.0861503556f, 0.0704703331f, 0.396895647f, -0.051010862f, -0.0562685095f, 0.262358725f},
    {-0.249139264f, 0.423956722f, 0.473086774f, -0.155955851f, 0.306762338f, -0.358979195f, 0.332350194f, 0.0233899467f, -0.00978337321f, -0.127440333f, -0.130130202f, 0.217772484f, -0.0966829583f, -0.0724329874f, -0.204770759f, -0.0435467213f},
    {0.197974116f, -0.0613623001f, 0.304169297f, -0.103845574f, -0.150738358f, 0.125003114f, -0.446614116f, 0.133079782f, 0.122384027f, 0.150872529f, -0.0692532882f, 0.3687433f, 0.112886637f, -0.0672961175f, -0.347222f, 0.434604108f},
    {0.218689799f, -0.000186441161f, 0.0433806404f, 0.0826132596f, -0.302085102f, -0.0240316428f, 0.215282798f, 0.0299284849f, -0.335334361f, -0.231925547f, 0.229862332f, 0.00503831496f, 0.316073835f, -0.138520926f, -0.43254742f, -0.215865821f},
    {-0.154545143f, -0.0175919961f, 0.424767494f, 0.0118142636f, -0.172165751f, 0.225473017f, -1.17021644f, -0.147694036f, -0.0826330408f, 0.0208070353f, 0.0251897518f, 0.16252695f, 0.104419515f, 0.06029379f, -1.07184672f, 0.167826131f},
};
alignas(16) constexpr float kCoachB1[24] = {
    0.211438075f, -0.0231472794f, 0.114083193f, -0.0226823483f, 0.107170671f, -0.0215146448f, 0.0800785571f, -0.0354695693f, 0.252977073f, -0.0790133551f, 0.214566022f, -0.0436234921f, 0.0759781897f, 0.0603944249f, -0.136601567f, 0.0512561165f, -0.0626595691f, -0.047031533f, 0.0525184944f, 0.0418892168f, 0.286527455f, 0.235964462f, -0.0341276973f, -0.00958672352f};
alignas(16) constexpr float kCoachW2[12][24] = {
    {0.639871299f, -0.167632297f, -0.551678002f, -0.586596429f, -0.270685196f, 0.211035699f, -0.0834235027f, 0.147427961f, 0.147473812f, 0.0462669507f, -0.746935964f, -0.149270937f, -0.342640281f, 0.510693192f, -0.430772513f, 0.00913906377f, -0.65964222f, -0.0592952296f, -0.281850547f, -0.362755835f, 0.0725784972f, 0.64419049f, -0.247867182f, -0.419483215f},
    {-0.0146823525f, 0.114193618f, 0.294851601f, -0.272853613f, -0.198200017f, -0.212040707f, -0.0491623282f, -0.147433132f, -0.145287812f, -0.344235241f, -0.230116129f, 0.213521063f, -0.153789818f, -0.131609857f, 0.24788034f, -0.201332226f, 0.123283029f, -0.183642939f, -0.245014548f, 0.117502153f, 0.0375887156f, -0.292983949f, 0.321637809f, 0.135002494f},
    {0.55577451f, 0.566711724f, -0.504694462f, -0.534019053f, 0.0727251023f, -0.270058483f, -0.00608288869f, -0.116497397f, 0.518584609f, 0.0178483836f, -1.08544898f, 1.1126709f, -0.119217321f, 0.478834778f, 0.399380744f, 0.272201747f, -0.0669550374f, -0.943064809f, 0.0231127702f, 0.316613495f, 0.159619927f, 0.108640261f, 0.222167552f, -0.85820967f},
    {0.17969647f, 0.035891138f, -1.08981776f, -0.270450026f, 0.00348274829f, 0.201136395f, 0.347313672f, 0.167322502f, 0.32791838f, -0.138344258f, -0.722497523f, 0.742724657f, -0.376758575f, 0.299104154f, 0.289215446f, 0.105666526f, 0.126176342f, -1.11723304f, -0.395659417f, 0.257130265f, 0.368966699f, 0.369172156f, -0.260363758f, -0.538258731f},
    {0.0751579031f, 0.0658700466f, 0.045534648f, -0.282010496f, 0.233969137f, -0.16041185f, 0.180366471f, 0.00258211885f, 0.0310573708f, -0.058883559f, 0.133237168f, -0.131498203f, 0.0382717848f, -0.389210999f, 0.239292696f, -0.0251382291f, 0.187877715f, -0.131231815f, 0.0133845471f, 0.0974330604f, -0.317230076f, 0.045030605f, 0.276474684f, -0.123346522f},
    {-0.492368639f, -1.74499094f, -0.000269343378f, 0.476787448f, 0.123673603f, 0.0260140132f, -0.0247679651f, -0.0594942085f, -0.496411234f, 0.273102671f, -2.63617063f, -1.87340951f, 0.28060931f, -0.759929061f, -0.745409846f, 0.0937532932f, -0.159540251f, 0.0733010173f, -0.0463644937f, 0.195442617f, 0.0330377556f, -0.138871789f, -0.0535653904f, -0.12434718f},
    {0.0292534791f, -0.547021031f, 0.322255999f, 0.112328082f, 0.441565007f, 0.122405231f, -0.0987722278f, -0.183032021f, -0.114931621f, -0.463576019f, 0.837196827f, -0.806579053f, 0.229796812f, 0.0290452335f, -0.167801037f, -0.0652277172f, 0.255987883f, -0.170861214f, 0.0178006981f, -0.198980987f, 0.419076264f, 0.337837547f, -0.231186122f, 0.20444563f},
    {-0.0277118608f, 0.0254389457f, 0.0191786475f, 0.196601212f, 0.16825293f, -0.287271678f, -0.477934599f, 0.23630102f, -0.0433299467f, 0.216340095f, 0.0841705054f, -0.160099059f, -0.401300997f, 0.0531647839f, -0.0755491704f, 0.2829521f, 0.24238272f, -0.244100139f, 0.0704628527f, -0.0469338931f, -0.784810781f, -0.115968056f, 0.251709014f, 0.0315882303f},
    {-0.376470357f, 0.202852279f, 0.334006786f, 0.0860298052f, -0.0171915572f, 0.180851787f, 0.105280079f, -0.397756815f, 0.397071064f, -0.245606631f, -0.268483877f, 0.0529562831f, -0.0806453526f, 0.280312896f, -0.115830906f, -0.26409027f, 0.0127771031f, 0.0492036119f, -0.396769285f, -0.0237416029f, -0.353197694f, -0.383961558f, -0.413027227f, 0.300715923f},
    {-0.0805242285f, 0.725331128f, -1.26116478f, 0.193432942f, 0.506834149f, -0.259452224f, -0.0589115731f, 0.225112125f, -0.292935997f, 0.100873828f, -0.100427508f, -0.031483788f, 0.382796347f, 0.282553375f, -0.152538165f, 0.0809740648f, -0.0653186068f, 0.32907331f, -0.375323683f, -0.081936866f, -0.252694666f, 0.290184438f, -0.0688082278f, -1.0057739f},
    {-0.265762061f, 0.030753389f, -0.285340786f, -0.417491823f, 0.0335065015f, 0.329877049f, 0.225982338f, -0.113498874f, -0.377042979f, 0.0147904595f, -0.100738838f, -0.196651489f, 0.226592734f, -0.25071767f, 0.130937651f, -0.245938882f, 0.0375838913f, -0.317775905f, -0.331996739f, -0.0590053685f, -0.179883793f, -0.16805689f, 0.362095743f, -0.107002184f},
    {0.046967946f, 0.686697662f, 0.169682115f, -0.0114422077f, 0.0855116919f, 0.231657803f, 0.11344596f, 0.0743945464f, -0.0986437052f, -0.00753221055f, -0.763247252f, 0.769430935f, -0.056737043f, 0.355208814f, 0.335575044f, 0.0192818735f, -0.184273362f, -0.124760248f, 0.175003603f, -0.166827813f, 0.198094666f, 0.316480964f, 0.331700861f, 0.309828132f},
};
alignas(16) constexpr float kCoachB2[12] = {
    -0.0231609736f, 0.0f, 0.21713759f, 0.0164022166f, -0.149709567f, 0.058482524f, 0.237278283f, -0.05073376f, -0.0635242239f, 0.0704508647f, -0.0587016977f, 0.116377912f};
alignas(16) constexpr float kCoachW3[7][12] = {
    {0.92746377f, -0.0699771643f, 0.854348421f, 1.15919781f, 0.359579384f, -0.716685176f, -0.691048563f, 0.446841747f, 0.211811826f, -0.311743349f, 0.272025436f, 0.372771025f},
    {-0.117710017f, -0.483425558f, 0.274237782f, -0.455575347f, -0.269394279f, 0.0579713322f, 0.137975931f, -0.506318927f, -0.470265716f, -0.569893599f, -0.293435752f, 0.326739728f},
    {0.0372198746f, -0.436752409f, 1.20951557f, -0.380311519f, 0.35676387f, -0.000599937397f, -0.0492596328f, -0.100899458f, 0.335973322f, -0.0393440351f, -0.166784331f, 0.0036436161f},
    {-0.0370359384f, -0.181341618f, -0.281225026f, 0.96422255f, 0.285335004f, 0.00614478765f, 0.0384477228f, -0.195363253f, 0.0770929903f, -0.207366914f, -0.504499912f, 0.239488974f},
    {-0.00286822137f, 0.157639384f, 0.0981985182f, 0.0951962098f, -0.387855053f, -0.0135287447f, 0.000753119879f, 0.110048071f, 0.427691698f, -0.0194895621f, -0.245703205f, 0.0150094796f},
    {0.835397899f, -0.188360661f, -1.09098351f, -0.521882772f, 0.0426245145f, -1.19588745f, -0.24179998f, -0.203951582f, -0.0186615903f, 0.659202754f, 0.408875376f, 0.27795288f},
    {-0.875918627f, 0.553455174f, -0.0883142725f, 0.241381526f, 0.550667346f, 1.16113985f, 0.394191921f, -0.427641511f, -0.0388276279f, 0.0433717482f, -0.0443542562f, -0.467621744f},
};
alignas(16) constexpr float kCoachB3[7] = {
    -0.158989206f, 0.266507357f, 0.0980121344f, 0.0437526591f, 0.0145232305f, 0.0205392819f, 0.118532091f};
// END GENERATED COACH WEIGHTS

inline SharedTelemetryBlock* block(void* p) {
  return static_cast<SharedTelemetryBlock*>(p);
}

inline float clampf(float v, float lo, float hi) {
  return v < lo ? lo : (v > hi ? hi : v);
}

inline float dot4_aligned(const float* x, const float* w, int n) {
#if defined(STRIDE_NEON)
  float32x4_t acc = vdupq_n_f32(0.0f);
  for (int i = 0; i < n; i += 4) {
    acc = vfmaq_f32(acc, vld1q_f32(x + i), vld1q_f32(w + i));
  }
  return vaddvq_f32(acc);
#else
  float acc = 0.0f;
  for (int i = 0; i < n; ++i) acc += x[i] * w[i];
  return acc;
#endif
}

#if defined(STRIDE_NEON)
// Fast NEON sine via range reduction + 5th-order odd polynomial (max err < 1e-3 on [-pi,pi]).
inline float32x4_t neon_sinq(float32x4_t x) {
  const float32x4_t k = vrndnq_f32(vmulq_f32(x, vdupq_n_f32(kInvTwoPi)));
  float32x4_t r = vsubq_f32(x, vmulq_f32(k, vdupq_n_f32(kTwoPi)));
  const float32x4_t r2 = vmulq_f32(r, r);
  // 1 - r2/6 * (1 - r2/20 * (1 - r2/42))
  float32x4_t poly = vfmaq_f32(vdupq_n_f32(1.0f), r2, vdupq_n_f32(-1.0f / 42.0f));
  poly = vfmaq_f32(vdupq_n_f32(1.0f), r2, vmulq_f32(vdupq_n_f32(-1.0f / 20.0f), poly));
  poly = vfmaq_f32(vdupq_n_f32(1.0f), r2, vmulq_f32(vdupq_n_f32(-1.0f / 6.0f), poly));
  return vmulq_f32(r, poly);
}
#endif

}  // namespace

STRIDE_API int stride_core_size() { return kBlockBytes; }
STRIDE_API int stride_core_float_slots() { return kFloats; }
STRIDE_API int stride_core_int_slots() { return kInts; }
STRIDE_API int stride_core_max_runners() { return kMaxRunners; }
STRIDE_API void* stride_core_block() {
  static SharedTelemetryBlock g_block;
  return &g_block;
}

STRIDE_API void stride_core_init(void* p) {
  auto* b = block(p);
  std::memset(b, 0, sizeof(*b));
  b->i[I_MAGIC] = kMagic;
}

STRIDE_API void stride_core_commit(void* p, int32_t revision) {
  auto* b = block(p);
  b->i[I_REVISION] = revision;
  b->i[I_MAGIC] = kMagic;
  b->i[I_TICKS] = b->i[I_TICKS] + 1;
}

// ACSM running energy model, matches lib/state.dart _kcalPerSec.
STRIDE_API float stride_core_kcal_per_sec(float kmh, float inclinePct, float weightKg) {
  if (kmh < 0.5f) return 0.0f;
  const float v = kmh * (1000.0f / 60.0f);
  const float g = inclinePct * 0.01f;
  const float vo2 = kmh < 8.0f
                        ? (0.1f * v + 1.8f * v * g + 3.5f)
                        : (0.2f * v + 0.9f * v * g + 3.5f);
  return vo2 * weightKg * (5.0f / 60000.0f);
}

// Biomechanical stride length, matches lib/models.dart strideLengthM.
STRIDE_API float stride_core_stride_length(float heightCm, float kmh, float inclinePct) {
  const float h = heightCm * 0.01f;
  float factor;
  if (kmh < 6.5f) {
    factor = clampf(0.21f + kmh * 0.04f, 0.28f, 0.47f);
  } else if (kmh < 7.5f) {
    factor = 0.47f - (kmh - 6.5f) * 0.02f;
  } else {
    factor = clampf(0.45f + (kmh - 7.5f) * 0.042f, 0.45f, 0.78f);
  }
  const float slopeAdj = 1.0f - clampf(inclinePct, 0.0f, 15.0f) * 0.008f;
  return h * factor * slopeAdj;
}

// NEON 4-tap FIR filter over HR ring buffer (zero allocation, no GC pressure).
STRIDE_API float stride_core_hr_filter(void* p, int32_t bpm) {
  auto* b = block(p);
  float* ring = &b->f[F_HR_RING];
  ring[0] = ring[1];
  ring[1] = ring[2];
  ring[2] = ring[3];
  ring[3] = static_cast<float>(bpm);
#if defined(STRIDE_NEON)
  const float32x4_t v = vld1q_f32(ring);
  const float32x4_t w = vld1q_f32(kHrWeights);
  const float out = vaddvq_f32(vmulq_f32(v, w));
#else
  float out = 0.0f;
  for (int k = 0; k < 4; ++k) out += ring[k] * kHrWeights[k];
#endif
  b->f[F_HR] = static_cast<float>(bpm);
  b->f[F_HR_FILTERED] = out;
  return out;
}

// 6->8->2 MLP inference in float32x4_t NEON registers.
STRIDE_API void stride_core_mlp(void* p, const float* in6, float* out2) {
  alignas(16) float x[8] = {0, 0, 0, 0, 0, 0, 0, 0};
  if (in6 != nullptr) {
    for (int k = 0; k < kMlpIn; ++k) x[k] = in6[k];
  }
#if defined(STRIDE_NEON)
  const float32x4_t x0 = vld1q_f32(x);
  const float32x4_t x1 = vld1q_f32(x + 4);
  float32x4_t h0 = vld1q_f32(kB1);
  float32x4_t h1 = vld1q_f32(kB1 + 4);
  for (int j = 0; j < kMlpHidden; ++j) {
    const float32x4_t w0 = vld1q_f32(kW1[j]);
    const float32x4_t w1 = vld1q_f32(kW1[j] + 4);
    float32x4_t acc = vaddq_f32(vmulq_f32(x0, w0), vmulq_f32(x1, w1));
    acc = vaddq_f32(acc, (j < 4) ? h0 : h1);
    if (j < 4) h0 = vmaxq_f32(acc, vdupq_n_f32(0.0f));
    else h1 = vmaxq_f32(acc, vdupq_n_f32(0.0f));
  }
  const float32x4_t o0 = vaddq_f32(
      vaddq_f32(vmulq_f32(vld1q_f32(kW2[0]), h0),
                vmulq_f32(vld1q_f32(kW2[0] + 4), h1)),
      vdupq_n_f32(kB2[0]));
  const float32x4_t o1 = vaddq_f32(
      vaddq_f32(vmulq_f32(vld1q_f32(kW2[1]), h0),
                vmulq_f32(vld1q_f32(kW2[1] + 4), h1)),
      vdupq_n_f32(kB2[1]));
  out2[0] = vaddvq_f32(o0);
  out2[1] = vaddvq_f32(o1);
#else
  float h[kMlpHidden];
  for (int j = 0; j < kMlpHidden; ++j) {
    float acc = kB1[j];
    for (int k = 0; k < kMlpIn; ++k) acc += x[k] * kW1[j][k];
    h[j] = acc > 0.0f ? acc : 0.0f;
  }
  for (int o = 0; o < kMlpOut; ++o) {
    float acc = kB2[o];
    for (int j = 0; j < kMlpHidden; ++j) acc += h[j] * kW2[o][j];
    out2[o] = acc;
  }
#endif
  auto* b = block(p);
  b->f[F_MLP_HR_PRED] = out2[0];
  b->f[F_MLP_COACH_SPEED] = out2[1];
}

STRIDE_API int32_t stride_core_coach_available() {
  return kCoachWeightsReady;
}

// 16->24->12->7 trained coach MLP; all scratch storage stays on the stack.
STRIDE_API void stride_core_coach(const float* in16, float* out7) {
  if (in16 == nullptr || out7 == nullptr) return;
  alignas(16) float h1[kCoachHidden1];
  alignas(16) float h2[kCoachHidden2];
  for (int j = 0; j < kCoachHidden1; ++j) {
    const float value = dot4_aligned(in16, kCoachW1[j], kCoachIn) + kCoachB1[j];
    h1[j] = value > 0.0f ? value : 0.0f;
  }
  for (int j = 0; j < kCoachHidden2; ++j) {
    const float value = dot4_aligned(h1, kCoachW2[j], kCoachHidden1) + kCoachB2[j];
    h2[j] = value > 0.0f ? value : 0.0f;
  }
  for (int j = 0; j < kCoachOut; ++j) {
    out7[j] = dot4_aligned(h2, kCoachW3[j], kCoachHidden2) + kCoachB3[j];
  }
}

// Stack-based, allocation-free bytecode VM for training rules & goals.
STRIDE_API int32_t stride_core_bytecode(void* p, const uint8_t* code, int32_t len) {
  auto* b = block(p);
  float stack[32];
  int sp = 0;
  int pc = 0;
  int ops = 0;
  b->i[I_BYTECODE_HALT] = 0;
  auto push = [&](float v) {
    if (sp < 32) stack[sp++] = v;
  };
  auto pop = [&]() -> float { return sp > 0 ? stack[--sp] : 0.0f; };
  while (pc < len && ops < 256) {
    ++ops;
    const uint8_t op = code[pc++];
    switch (op) {
      case OP_HALT:
        b->i[I_BYTECODE_HALT] = 1;
        goto done;
      case OP_PUSH: {
        if (pc + 4 > len) goto done;
        uint32_t bits = 0;
        std::memcpy(&bits, code + pc, 4);
        float value;
        std::memcpy(&value, &bits, 4);
        pc += 4;
        push(value);
        break;
      }
      case OP_LOAD: {
        if (pc >= len) goto done;
        const int idx = code[pc++];
        push(idx < kFloats ? b->f[idx] : 0.0f);
        break;
      }
      case OP_STORE: {
        if (pc >= len) goto done;
        const int idx = code[pc++];
        const float v = pop();
        if (idx < kFloats) b->f[idx] = v;
        break;
      }
      case OP_ADD: { const float y = pop(), x = pop(); push(x + y); break; }
      case OP_SUB: { const float y = pop(), x = pop(); push(x - y); break; }
      case OP_MUL: { const float y = pop(), x = pop(); push(x * y); break; }
      case OP_DIV: { const float y = pop(), x = pop(); push(y != 0.0f ? x / y : 0.0f); break; }
      case OP_MIN: { const float y = pop(), x = pop(); push(x < y ? x : y); break; }
      case OP_MAX: { const float y = pop(), x = pop(); push(x > y ? x : y); break; }
      case OP_CLAMP: {
        const float hi = pop(), lo = pop(), v = pop();
        push(clampf(v, lo, hi));
        break;
      }
      case OP_LT: { const float y = pop(), x = pop(); push(x < y ? 1.0f : 0.0f); break; }
      case OP_GT: { const float y = pop(), x = pop(); push(x > y ? 1.0f : 0.0f); break; }
      case OP_JMP: {
        if (pc >= len) goto done;
        const int target = code[pc++];
        if (target < len) pc = target;
        break;
      }
      case OP_JZ: {
        if (pc >= len) goto done;
        const int target = code[pc++];
        if (pop() == 0.0f && target < len) pc = target;
        break;
      }
      case OP_DUP: push(sp > 0 ? stack[sp - 1] : 0.0f); break;
      case OP_ABS: push(std::fabs(pop())); break;
      case OP_NEG: push(-pop()); break;
      default: goto done;
    }
  }
done:
  const float top = sp > 0 ? stack[sp - 1] : 0.0f;
  b->i[I_BYTECODE_RESULT] = static_cast<int32_t>(top);
  return b->i[I_BYTECODE_RESULT];
}

STRIDE_API void stride_core_race_set_runner(
    void* p, int32_t idx, float base, float phase, float amp, int32_t isGhost) {
  if (idx < 0 || idx >= kMaxRunners) return;
  auto* b = block(p);
  b->f[F_RUNNER_BASE + idx] = base;
  b->f[F_RUNNER_PHASE + idx] = phase;
  b->f[F_RUNNER_AMP + idx] = amp;
  b->f[F_RUNNER_DIST + idx] = 0.0f;
  b->f[F_RUNNER_SPEED + idx] = base;
  b->i[I_RUNNER_IS_GHOST + idx] = isGhost;
  b->i[I_RUNNER_PLACE + idx] = idx + 1;
}

// NEON vectorized rival physics + SIMD rank estimation.
STRIDE_API void stride_core_race_step(
    void* p, float dt, int32_t elapsedSec, int32_t count,
    float userDistanceM, float userSpeedKmh) {
  auto* b = block(p);
  if (dt <= 0.0f) return;
  const int n = clampf(static_cast<float>(count), 0.0f, static_cast<float>(kMaxRunners));
  float* dist = &b->f[F_RUNNER_DIST];
  float* spd = &b->f[F_RUNNER_SPEED];
  const float* base = &b->f[F_RUNNER_BASE];
  const float* phase = &b->f[F_RUNNER_PHASE];
  const float* amp = &b->f[F_RUNNER_AMP];
  const float t = static_cast<float>(elapsedSec) * 0.045f;
#if defined(STRIDE_NEON)
  const float32x4_t dtv = vdupq_n_f32(dt);
  const float32x4_t inv36 = vdupq_n_f32(1.0f / 3.6f);
  const float32x4_t tv = vdupq_n_f32(t);
  const float32x4_t vmin = vdupq_n_f32(2.5f);
  const float32x4_t vmax = vdupq_n_f32(24.0f);
  int idx = 0;
  for (; idx + 4 <= n; idx += 4) {
    const float32x4_t angle = vaddq_f32(tv, vld1q_f32(phase + idx));
    float32x4_t s = vfmaq_f32(vld1q_f32(base + idx), neon_sinq(angle), vld1q_f32(amp + idx));
    s = vminq_f32(vmaxq_f32(s, vmin), vmax);
    const float32x4_t d = vfmaq_f32(vld1q_f32(dist + idx), vmulq_f32(s, inv36), dtv);
    vst1q_f32(spd + idx, s);
    vst1q_f32(dist + idx, d);
  }
  for (; idx < n; ++idx) {
    const float s = clampf(base[idx] + std::sin(t + phase[idx]) * amp[idx], 2.5f, 24.0f);
    spd[idx] = s;
    dist[idx] += s / 3.6f * dt;
  }
  // Vectorized comparison ranking: count riders strictly ahead for each slot.
  for (int j = 0; j < n; ++j) {
    const float32x4_t dj = vdupq_n_f32(dist[j]);
    int ahead = 0;
    int k = 0;
    for (; k + 4 <= n; k += 4) {
      const uint32x4_t gt = vcgtq_f32(vld1q_f32(dist + k), dj);
      ahead += (gt[0] ? 1 : 0) + (gt[1] ? 1 : 0) + (gt[2] ? 1 : 0) + (gt[3] ? 1 : 0);
    }
    for (; k < n; ++k) {
      if (dist[k] > dist[j]) ++ahead;
    }
    b->i[I_RUNNER_PLACE + j] = ahead + 1;
  }
#else
  for (int j = 0; j < n; ++j) {
    const float s = clampf(base[j] + std::sin(t + phase[j]) * amp[j], 2.5f, 24.0f);
    spd[j] = s;
    dist[j] += s / 3.6f * dt;
  }
  for (int j = 0; j < n; ++j) {
    int ahead = 0;
    for (int k = 0; k < n; ++k) {
      if (dist[k] > dist[j]) ++ahead;
    }
    b->i[I_RUNNER_PLACE + j] = ahead + 1;
  }
#endif
  b->f[F_RACE_DISTANCE] = userDistanceM;
  b->f[F_RACE_SPEED] = userSpeedKmh;
  b->f[F_TOTAL_RUNNERS] = static_cast<float>(n);
}

// Combined hot-path step: physics, HR zone, pace, filtered HR, MLP and bytecode rule in one FFI call.
STRIDE_API void stride_core_tick(
    void* p, float dt, float weightKg, float heightCm, float maxHr,
    float speedCalibration) {
  auto* b = block(p);
  const float v = b->f[F_SPEED];
  const float inc = b->f[F_INCLINE];
  const float kcalRate = stride_core_kcal_per_sec(v, inc, weightKg);
  b->f[F_KCAL_PER_SEC] = kcalRate;
  b->f[F_KCAL] += kcalRate * dt;
  b->f[F_STRIDE_LENGTH] = stride_core_stride_length(heightCm, v, inc);
  b->f[F_PACE] = v >= 0.5f ? (60.0f / v) : 0.0f;
  const float hr = b->f[F_HR_FILTERED] > 0.0f ? b->f[F_HR_FILTERED] : b->f[F_HR];
  const float ratio = maxHr > 0.0f ? hr / maxHr : 0.0f;
  const float zone = ratio < 0.6f ? 1.0f
                   : ratio < 0.7f ? 2.0f
                   : ratio < 0.8f ? 3.0f
                   : ratio < 0.9f ? 4.0f
                   : 5.0f;
  b->f[F_HR_ZONE] = hr > 0.0f ? zone : 0.0f;
  b->i[I_HR_ZONE] = hr > 0.0f ? static_cast<int32_t>(zone) : 0;
  const float in6[6] = {v, inc, hr, dt, b->f[F_TARGET_SPEED], speedCalibration};
  float out2[2];
  stride_core_mlp(p, in6, out2);
  b->f[F_COACH_SPEED] = clampf(out2[1] + b->f[F_TARGET_SPEED] * 0.85f, 1.0f, 20.0f);
}
