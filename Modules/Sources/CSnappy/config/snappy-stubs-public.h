// What snappy's CMake build writes from snappy-stubs-public.h.in: the
// release's version, from `project(Snappy VERSION ...)` in its CMakeLists.txt,
// and <sys/uio.h>, which macOS has. EngineVersionTests checks the version
// against the submodule's CMakeLists.txt: update both together.
#ifndef THIRD_PARTY_SNAPPY_OPENSOURCE_SNAPPY_STUBS_PUBLIC_H_
#define THIRD_PARTY_SNAPPY_OPENSOURCE_SNAPPY_STUBS_PUBLIC_H_

#include <cstddef>
#include <sys/uio.h>

#define SNAPPY_MAJOR 1
#define SNAPPY_MINOR 3
#define SNAPPY_PATCHLEVEL 1
#define SNAPPY_VERSION \
    ((SNAPPY_MAJOR << 16) | (SNAPPY_MINOR << 8) | SNAPPY_PATCHLEVEL)

#endif  // THIRD_PARTY_SNAPPY_OPENSOURCE_SNAPPY_STUBS_PUBLIC_H_
