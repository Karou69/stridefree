cmake_minimum_required(VERSION 3.22.1)
project("stride_core" LANGUAGES CXX)

add_library(stride_core SHARED stride_core.cpp)

target_compile_features(stride_core PRIVATE cxx_std_20)
set_target_properties(stride_core PROPERTIES
    CXX_STANDARD 20
    CXX_STANDARD_REQUIRED ON
    CXX_EXTENSIONS OFF
    POSITION_INDEPENDENT_CODE ON
)

if(CMAKE_ANDROID_ARCH_ABI STREQUAL "arm64-v8a" OR CMAKE_SYSTEM_PROCESSOR MATCHES "aarch64|ARM64")
    target_compile_options(stride_core PRIVATE
        -O3
        -march=armv8.2-a+simd
        -ffast-math
        -flto
        -fvisibility=hidden
        -fno-exceptions
        -fno-rtti
        -fno-unwind-tables
        -fno-asynchronous-unwind-tables
        -ffunction-sections
        -fdata-sections
        -g0
    )
    target_link_options(stride_core PRIVATE
        -flto
        -Wl,--gc-sections
        -Wl,--icf=safe
        -Wl,--strip-debug
    )
else()
    target_compile_options(stride_core PRIVATE
        -O3
        -ffast-math
        -fvisibility=hidden
        -fno-exceptions
        -fno-rtti
    )
endif()

find_library(log-lib log)
target_link_libraries(stride_core PRIVATE ${log-lib})
