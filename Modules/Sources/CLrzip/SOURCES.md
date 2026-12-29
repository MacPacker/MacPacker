# CLrzip Source Curation Manifest

lrzip 0.7.3, Con Kolivas's long-range compressor: the lrzip engine, which
reads `.lrz` and the stream around a `.tar.lrz`, and writes them when lrzip
0.7 is picked: what lrzip 0.7 writes, lrzip 0.6 can't read, so lrzip 0.660
writes them by default (`../CLrzip06/SOURCES.md`). lrzip has no
library: its code ends the process on any error. So MacPacker builds lrzip's
own program and runs it as a process of its own (`LrzipCodec`): the `lrzip`
program SwiftPM builds for the tests, and the `lrzip` target of the Xcode
project, which both apps carry in `Contents/MacOS`. Both are `Sources/lrzip/main.c`
on this target.

`lrzipSources` in `Package.swift` lists what the `CLrzip` target compiles;
update both together.

## What is vendored, unmodified

- `vendor/lrzip`: submodule at tag `v0.7.3` of https://github.com/ckolivas/lrzip.
  GPL-2.0-or-later (`vendor/lrzip/COPYING`). It carries libzpaq 7.15 by Matt
  Mahoney (its header says 7.12) and Igor Pavlov's LZMA SDK, both in the public
  domain; libzpaq includes libdivsufsort-lite by Yuta Mori, MIT.
## What is compiled

- `lrzip_main.c` -- includes `vendor/lrzip/main.c` as it is: `Package.swift`
  renames its `main` to `lrzip_main`, as SwiftPM takes any target with a
  `main.c` for a program. `include/CLrzip.h` declares it.
- `nolzo.c`, `nolzo/lzo/` -- the three LZO functions lrzip calls, and LZO's
  headers, without LZO: left out until its author's App Store permission is
  in (#228). LZO is lrzip's for `lrzip -l`, which MacPacker never passes;
  reading what `-l` wrote fails, and MacPacker says it is compressed with LZO.
  `../CLrzip06/nolzo.c` compiles it for lrzip 0.660.
- `commoncrypto.c` -- lrzip's MD5, AES and SHA-512 on Apple's CommonCrypto,
  in place of the copies lrzip carries: `md5.c` (GNU, copyright the Free
  Software Foundation) and `aes.c` and `sha4.c` (PolarSSL), so MacPacker ships
  none of their code. Same functions, as lrzip's own headers declare them.
  `../CLrzip06/commoncrypto.c` compiles it against lrzip 0.660's headers.
- `vendor/lrzip/*.c` -- the program and its compressor: `filters.c`, `gcm.c`,
  `lrzip.c`, `runzip.c`, `rzip.c`, `stream.c`, `util.c`
- `vendor/lrzip/libzpaq/libzpaq.cpp`, `zpaq_lrzip.cpp`
- `vendor/lrzip/lzma/C/` -- the LZMA encoder and decoder and what they take:
  `7zCrc.c`, `7zCrcOpt.c`, `Alloc.c`, `Bra.c`, `Bra86.c`, `CpuArch.c`,
  `Delta.c`, `LzFind.c`, `LzFindMt.c`, `LzFindOpt.c`, `LzmaDec.c`, `LzmaEnc.c`,
  `LzmaLib.c`, `Threads.c`

`config/config.h` stands in for the one lrzip's `configure` writes, with what
it finds on macOS, the same for arm64 and x86_64. `NOJIT` leaves out libzpaq's
JIT, which writes x86 code to run, as the hardened runtime forbids.

Left out: lrzip's `md5.c`, `aes.c` and `sha4.c` (see `commoncrypto.c`),
`decompress_demo.c` and the rest of the LZMA SDK.

lrzip tests whether a block is worth compressing with LZ4, which it takes from
the `CLz4` target: LZ4 1.11.1, BSD-2-Clause (`../CLz4/SOURCES.md`).

## License

lrzip is GPL-2.0-or-later. MacPacker runs the program it makes as a separate
program; this folder, with `../CLz4`, is its complete source, and
`config/config.h` and `lrzip_main.c` how it is built.

Con Kolivas allowed MacPacker to distribute lrzip through the App Store:
`APP_STORE_PERMISSION.md` records where and how.
