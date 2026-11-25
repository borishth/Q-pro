cmake_minimum_required(VERSION 3.22.1)

# Wraps Cactus' prebuilt *static* engine (libcactus.a, one per ABI, taken from
# the 4.0.0 release at huggingface.co/Cactus-Compute/cactus) in a *shared*
# library.
#
# Dart's FFI can only open a shared object — `DynamicLibrary.open` has nothing
# to do with a .a — so this target exists purely to turn the archive into
# libcactus_engine.so, which ships in the APK and is what
# core/services/cactus_engine.dart opens by name.
project(cactus_engine LANGUAGES CXX)

add_library(cactus_prebuilt STATIC IMPORTED)
set_target_properties(cactus_prebuilt PROPERTIES
    IMPORTED_LOCATION "${CMAKE_CURRENT_SOURCE_DIR}/libs/${ANDROID_ABI}/libcactus.a")

add_library(cactus_engine SHARED bridge.cpp)

target_include_directories(cactus_engine PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")

# --whole-archive is the point of this file: bridge.cpp calls none of the
# engine's functions, so without it the linker would discard every object in
# the archive and produce a .so that exports nothing. The engine's own
# `CACTUS_API` already marks the twelve entry points default-visibility.
target_link_libraries(cactus_engine
    PRIVATE
    -Wl,--whole-archive
    cactus_prebuilt
    -Wl,--no-whole-archive
    log   # the engine logs through __android_log_*
    m     # log/logf
)
