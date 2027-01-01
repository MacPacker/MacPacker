# CLz4 Source Curation Manifest

LZ4 1.11.1 by Yann Collet: the LZ4 engine, which reads `.lz4` and the stream
around a `.tar.lz4`, and the LZ4 that lrzip compresses with (`CLrzip`). The
submodule tracks a release tag of https://github.com/lz4/lz4, unmodified. Its
library, `lib/`, is BSD-2-Clause (`vendor/lz4/lib/LICENSE`); the rest of the
repository, its programs, is GPL and not compiled.

`lz4Sources` in `Package.swift` lists what the `CLz4` target compiles;
update both together.

- `vendor/lz4/lib/lz4.c` -- the block format, what lrzip uses
- `vendor/lz4/lib/lz4frame.c` -- the frame format, what a `.lz4` file is
- `vendor/lz4/lib/lz4hc.c`, `xxhash.c` -- what `lz4frame.c` takes

Left out: `lz4file.c`, and everything outside `lib/`.
