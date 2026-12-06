# CLrzip Source Curation Manifest

lrzip 0.7.3, Con Kolivas's long-range compressor: the lrzip engine, which
reads and writes `.lrz` and the stream around a `.tar.lrz`. lrzip has no
library: its code ends the process on any error. So MacPacker builds lrzip's
own program and runs it as a process of its own (`LrzipCodec`): the `lrzip`
program SwiftPM builds for the tests, and the `lrzip` target of the Xcode
project, which both apps carry in `Contents/MacOS`. Both are `Sources/lrzip/main.c`
on this target.

`lrzipSources` in `Package.swift` lists what the `CLrzip` target compiles;
update both together.

## What is vendored, unmodified

- `vendor/lrzip`: submodule at tag `v0.7.3` of https://github.com/ckolivas/lrzip.
  GPL-2.0-or-later (`vendor/lrzip/COPYING`). It carries libzpaq 7.12 by Matt
  Mahoney and Igor Pavlov's LZMA SDK, both in the public domain.
- `vendor/lz4`: submodule at tag `v1.11.1` of https://github.com/lz4/lz4. Only
  `lib/lz4.c`, BSD-2-Clause (`vendor/lz4/lib/LICENSE`), with which lrzip tests
  whether a block is worth compressing.
- `vendor/lzo`: LZO 2.10 by Markus F.X.J. Oberhumer, for `lrzip -l`.
  GPL-2.0-or-later (`vendor/lzo/COPYING`). LZO keeps no public git repository,
  so this is the release as published, unpacked:
  - https://www.oberhumer.com/opensource/lzo/download/lzo-2.10.tar.gz
  - SHA-256 `c0f892943208266f9b6543b3ae308fab6284c5c90e627931446fb49b4221a072`

  To update: replace the folder with the new release, unpacked, and record its
  address and checksum here.

## What is compiled

- `lrzip_main.c` -- includes `vendor/lrzip/main.c` as it is: `Package.swift`
  renames its `main` to `lrzip_main`, as SwiftPM takes any target with a
  `main.c` for a program. `include/CLrzip.h` declares it.
- `vendor/lrzip/*.c` -- the program and its compressor: `aes.c`, `filters.c`,
  `gcm.c`, `lrzip.c`, `md5.c`, `runzip.c`, `rzip.c`, `sha4.c`, `stream.c`,
  `util.c`
- `vendor/lrzip/libzpaq/libzpaq.cpp`, `zpaq_lrzip.cpp`
- `vendor/lrzip/lzma/C/` -- the LZMA encoder and decoder and what they take:
  `7zCrc.c`, `7zCrcOpt.c`, `Alloc.c`, `Bra.c`, `Bra86.c`, `CpuArch.c`,
  `Delta.c`, `LzFind.c`, `LzFindMt.c`, `LzFindOpt.c`, `LzmaDec.c`, `LzmaEnc.c`,
  `LzmaLib.c`, `Threads.c`
- `vendor/lz4/lib/lz4.c`
- `vendor/lzo/src/lzo1x_1.c`, `lzo1x_d2.c`, `lzo_init.c` -- LZO1X, the one
  algorithm lrzip uses

`config/config.h` stands in for the one lrzip's `configure` writes, with what
it finds on macOS, the same for arm64 and x86_64. `NOJIT` leaves out libzpaq's
JIT, which writes x86 code to run, as the hardened runtime forbids.

Left out: lrzip's `decompress_demo.c` and the rest of the LZMA SDK; lz4's
other files and its programs; LZO's other algorithms, its examples and tests.

## License

lrzip and LZO are GPL-2.0-or-later. MacPacker runs the program they make as a
separate program; this folder is its complete source, and `config/config.h`
and `lrzip_main.c` how it is built.
