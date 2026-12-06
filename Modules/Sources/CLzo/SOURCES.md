# CLzo Source Curation Manifest

LZO 2.10 by Markus F.X.J. Oberhumer: LZO1X, the algorithm `lrzip -l`
compresses with, for both lrzip programs (`../CLrzip`, `../CLrzip06`). Nothing
else in MacPacker uses it.

`lzoSources` in `Package.swift` lists what the `CLzo` target compiles; update
both together.

## What is vendored, unmodified

- `vendor/lzo`: GPL-2.0-or-later (`vendor/lzo/COPYING`). LZO keeps no public
  git repository, so this is a submodule of https://github.com/MacPacker/lzo,
  which holds its releases unpacked and unmodified, one commit and tag each.
  Tag `v2.10` is:
  - https://www.oberhumer.com/opensource/lzo/download/lzo-2.10.tar.gz
  - SHA-256 `c0f892943208266f9b6543b3ae308fab6284c5c90e627931446fb49b4221a072`

  To update: check the new release's checksum, commit it unpacked to
  MacPacker/lzo in place of the old one, tag it, and move the submodule to the
  tag.

## What is compiled

- `vendor/lzo/src/lzo1x_1.c`, `lzo1x_d2.c`, `lzo_init.c` -- LZO1X's
  compressor, its checked decompressor, and LZO's start-up check

`include/CLzo.h` is empty: the lrzip programs include LZO's own headers from
`vendor/lzo/include`.

Left out: LZO's other algorithms, its examples and tests.

## License

GPL-2.0-or-later: it is compiled into the lrzip programs only, which MacPacker
runs as separate programs.
