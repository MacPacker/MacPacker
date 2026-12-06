# CZstd Source Curation Manifest

Meta's zstd 1.6.0: the Zstandard engine, which reads and writes `.zst` and the
stream around a `.tar.zst`. The submodule tracks a release tag of
https://github.com/facebook/zstd, unmodified. BSD (`vendor/zstd/LICENSE`).

`zstdSources` in `Package.swift` lists what the `CZstd` target compiles;
update both together. `ZSTD_DISABLE_ASM` keeps the decoder in C on both
architectures.

- `vendor/zstd/lib/common/*.c` -- shared code
- `vendor/zstd/lib/compress/` -- the compressor
- `vendor/zstd/lib/decompress/*.c` -- the decompressor; not
  `huf_decompress_amd64.S`
