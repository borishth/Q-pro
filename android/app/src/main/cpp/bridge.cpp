// A shared library needs at least one translation unit of its own; the twelve
// entry points it exports all come from libcactus.a via --whole-archive (see
// CMakeLists.txt), so nothing here is called from Dart.
//
// Including the header keeps this file honest: if a future engine release
// changes a signature, this stops compiling instead of failing at runtime
// against the FFI bindings in core/services/cactus_engine.dart.
#include "cactus.h"

namespace {

// Referencing the entry points makes the dependency explicit to anyone
// reading the build, and would catch a header/archive mismatch at link time.
[[maybe_unused]] const void* const kEntryPoints[] = {
    reinterpret_cast<const void*>(&cactus_load),
    reinterpret_cast<const void*>(&cactus_init),
    reinterpret_cast<const void*>(&cactus_transcribe),
    reinterpret_cast<const void*>(&cactus_set_audio),
    reinterpret_cast<const void*>(&cactus_reset),
    reinterpret_cast<const void*>(&cactus_last_error),
};

}  // namespace
