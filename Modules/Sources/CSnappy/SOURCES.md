# CSnappy Source Curation Manifest

Google's snappy 1.3.1: the Snappy engine, which reads and writes `.sz` and the
stream around a `.tar.sz`. The submodule tracks a release tag of
https://github.com/google/snappy, unmodified. BSD-3-Clause
(`vendor/snappy/COPYING`).

`snappySources` in `Package.swift` lists what the `CSnappy` target compiles;
update both together.

- `vendor/snappy/snappy.cc`, `snappy-c.cc`, `snappy-sinksource.cc`,
  `snappy-stubs-internal.cc` -- the library and its C API
- `crc32c.c` -- the CRC-32C the framing format checks each chunk with, which
  the library doesn't have: in hardware, as both architectures can
- `version.cc` -- snappy's version, which the library has no function for

`.sz` files are snappy's framing format (`vendor/snappy/framing_format.txt`),
which the library leaves to whoever writes the file: `SnappyCodec` reads and
writes it.

`config/config.h` and `config/snappy-stubs-public.h` stand in for the two
headers snappy's CMake build writes, from `cmake/config.h.in` and
`snappy-stubs-public.h.in`. The CPU features in `config.h` follow what the
compiler targets, as CMake's checks find them. `snappy-stubs-public.h` holds the
version from `project(Snappy VERSION ...)` in `vendor/snappy/CMakeLists.txt`:
update it with the submodule. `EngineVersionTests` checks the two agree.

Left out: the tests, the benchmark and the fuzzers (`snappy-test.cc`,
`snappy_*.cc`), and snappy's own submodules, `third_party/benchmark` and
`third_party/googletest`, which only they need.
