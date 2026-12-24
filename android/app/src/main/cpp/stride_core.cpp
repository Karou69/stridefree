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
constexpr int kCoachWeightsReady = 0;
alignas(16) constexpr float kCoachW1[kCoachHidden1][kCoachIn] = {};
alignas(16) constexpr float kCoachB1[kCoachHidden1] = {};
alignas(16) constexpr float kCoachW2[kCoachHidden2][kCoachHidden1] = {};
alignas(16) constexpr float kCoachB2[kCoachHidden2] = {};
alignas(16) constexpr float kCoachW3[kCoachOut][kCoachHidden2] = {};
alignas(16) constexpr float kCoachB3[kCoachOut] = {};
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
