# CZlib Source Curation Manifest

zlib 1.4 by Jean-loup Gailly and Mark Adler: the deflate that `GzipWriter`
writes gzip with, a block per core, as pigz does. The submodule tracks a
release tag of https://github.com/madler/zlib, unmodified. zlib License
(`vendor/zlib/LICENSE`).

`zlibSources` in `Package.swift` lists what the `CZlib` target compiles;
update both together.

- `vendor/zlib/deflate.c`, `trees.c`, `zutil.c` -- deflate
- `vendor/zlib/crc32.c`, `adler32.c` -- the checksums: gzip's CRC-32, and
  the Adler-32 deflate links against
- `gzip_blocks.c` -- one block of raw deflate, primed with the 32 KiB before
  it, and the CRC-32 helpers `GzipWriter` calls

zlib is built with `Z_PREFIX`: its symbols carry a `z_` prefix, so they don't
clash with macOS's libz, which libarchive and XADMaster keep using.

Left out: inflate (7-Zip opens gzip), the gz*
file functions, the examples, the tests and `contrib/`.
