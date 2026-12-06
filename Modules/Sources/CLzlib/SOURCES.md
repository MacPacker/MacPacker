# CLzlib Source Curation Manifest

lzlib 1.16, the lzip format's own library: the lzlib engine, which reads and
writes `.lz` and the stream around a `.tar.lz`. BSD 2-clause
(`vendor/lzlib/COPYING`).

lzlib keeps no public git repository, so `vendor/lzlib` is the release as
published, unmodified:

- https://download.savannah.gnu.org/releases/lzip/lzlib/lzlib-1.16.tar.gz
- SHA-256 `203228de911780309dad6813e51541d7ea89469784f01cb661edba080ff1b038`

To update: replace the folder with the new release, unpacked, and record its
address and checksum here.

- `vendor/lzlib/lzlib.c` -- the library; it includes `cbuffer.c`,
  `decoder.c`, `encoder_base.c`, `encoder.c` and `fast_encoder.c` itself

Left out: the programs that come with it — `minilzip.c` (GPL, `COPYING.GPL`)
and its `carg_parser.c`, the examples `bbexample.c` and `ffexample.c`, and the
test `lzcheck.c`.
