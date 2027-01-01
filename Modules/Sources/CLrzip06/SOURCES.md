# CLrzip06 Source Curation Manifest

lrzip 0.660 by Con Kolivas: the lrzip that writes `.lrz` and `.tar.lrz` by
default. lrzip 0.7 changed the format: what it writes, lrzip 0.6 can't read,
and 0.6 is the lrzip of Keka and of most Linux distributions. MacPacker reads
with lrzip 0.7.3 (`../CLrzip`), which reads both: lrzip 0.660 can't decompress
on macOS (fixed upstream in 0a20786, first released in 0.7.2), so it only
writes. The save options pick lrzip 0.7.3 instead.

lrzip has no library: its code ends the process on any error. So MacPacker
builds lrzip's own program and runs it as a process of its own
(`LrzipCodec`): the `lrzip06` program SwiftPM builds for the tests, and the
`lrzip06` target of the Xcode project, which both apps carry in
`Contents/MacOS`. Both are `Sources/lrzip06/main.c` on this target.

`lrzip06Sources` in `Package.swift` lists what the `CLrzip06` target
compiles; update both together.

## What is vendored, unmodified

- `vendor/lrzip`: submodule at tag `v0.660` of https://github.com/ckolivas/lrzip,
  the repository `../CLrzip` tracks. GPL-2.0-or-later (`vendor/lrzip/COPYING`).
  It carries libzpaq 5.01 by Matt Mahoney, (C) 2011 Dell Inc. under a permissive
  license, and Igor Pavlov's LZMA SDK, in the public domain.

## What is compiled

- `lrzip_main.c` -- includes `vendor/lrzip/main.c` as it is: `Package.swift`
  renames its `main` to `lrzip_main`, as SwiftPM takes any target with a
  `main.c` for a program. `include/CLrzip06.h` declares it.
- `commoncrypto.c` -- includes `../CLrzip/commoncrypto.c`: lrzip's MD5, AES and
  SHA-512 on Apple's CommonCrypto, in place of lrzip's `md5.c`, `aes.c` and
  `sha4.c`, compiled against this lrzip's headers.
- `nolzo.c` -- includes `../CLrzip/nolzo.c`: the three LZO functions lrzip
  calls, without LZO, as for lrzip 0.7.3.
- `vendor/lrzip/*.c` -- the program and its compressor: `lrzip.c`, `runzip.c`,
  `rzip.c`, `stream.c`, `util.c`
- `vendor/lrzip/libzpaq/libzpaq.cpp`
- `vendor/lrzip/lzma/C/` -- the LZMA encoder and decoder and what they take,
  as lrzip's build picks them without assembly: `7zCrc.c`, `Alloc.c`,
  `LzFind.c`, `LzFindMt.c`, `LzmaDec.c`, `LzmaEnc.c`, `LzmaLib.c`, `Threads.c`

`config/config.h` stands in for the one lrzip's `configure` writes: the same
as `../CLrzip`'s but for the version. `NOJIT` leaves out libzpaq's JIT, which
writes x86 code to run, as the hardened runtime forbids.

Left out: lrzip's `md5.c`, `aes.c` and `sha4.c` (see `commoncrypto.c`),
`decompress_demo.c`, `7zCrcT8.c` (the assembly build's) and the rest of the
LZMA SDK.

lrzip tests whether a block is worth compressing with LZ4 (`../CLz4`). LZO,
which `lrzip -l` compresses with, is left out for now (`nolzo.c`).

## License

lrzip is GPL-2.0-or-later. MacPacker runs the program it makes as a separate
program; this folder, with `../CLrzip/commoncrypto.c`, `../CLrzip/nolzo.c`,
`../CLrzip/nolzo` and `../CLz4`, is its complete source, and `config/config.h`
and `lrzip_main.c` how it is built.

Con Kolivas allowed MacPacker to distribute lrzip through the App Store:
`../CLrzip/APP_STORE_PERMISSION.md` records where and how.
