//
//  CZlib.h
//
//  zlib's deflate, as the gzip writer uses it: one block of a gzip stream at a
//  time, so that several are compressed at once, as pigz does. zlib's own names
//  are prefixed (Z_PREFIX) and stay inside this target: libarchive and
//  XADMaster go on using the system's zlib.
//

#ifndef CZLIB_H
#define CZLIB_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// The most bytes `cz_deflate_block` writes for `length` bytes of input.
size_t cz_deflate_block_bound(size_t length);

/// Compresses `length` bytes at `input` as raw deflate at `level` (1-9), into
/// `output`, which holds `capacity` bytes. `dictionary` is the end of what the
/// stream holds before the block, up to 32 KiB, so that the block refers back
/// into it; NULL for the first. A block other than the last ends on a byte
/// boundary, the next one following it, and the last ends the stream. Returns
/// the bytes written, or -1.
long cz_deflate_block(int level, const void *dictionary, size_t dictionaryLength,
                      const void *input, size_t length, int last,
                      void *output, size_t capacity);

/// The CRC-32 of `length` bytes at `data`, gzip's, carried on from `crc`.
uint32_t cz_crc32(uint32_t crc, const void *data, size_t length);

/// The CRC-32 of two pieces one after the other, from each one's, the second
/// `length2` bytes long.
uint32_t cz_crc32_combine(uint32_t crc1, uint32_t crc2, int64_t length2);

/// zlib's version.
const char *cz_version(void);

#ifdef __cplusplus
}
#endif

#endif
