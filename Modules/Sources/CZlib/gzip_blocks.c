//
//  gzip_blocks.c
//
//  One block of a gzip stream at a time, as pigz compresses them: each primed
//  with the 32 KiB before it, so the blocks join into one deflate stream.
//

#include "CZlib.h"
#include "zlib.h"

size_t cz_deflate_block_bound(size_t length) {
    // deflateBound is for a whole stream; the empty stored block a sync flush
    // ends with, and its bit padding, fit in the slack
    return (size_t)deflateBound(NULL, (uLong)length) + 64;
}

long cz_deflate_block(int level, const void *dictionary, size_t dictionaryLength,
                      const void *input, size_t length, int last,
                      void *output, size_t capacity) {
    z_stream stream = {0};
    // raw deflate: the gzip header and trailer are the writer's
    if (deflateInit2(&stream, level, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY) != Z_OK) return -1;
    long written = -1;
    if (dictionaryLength == 0
        || deflateSetDictionary(&stream, dictionary, (uInt)dictionaryLength) == Z_OK) {
        stream.next_in = (Bytef *)input;
        stream.avail_in = (uInt)length;
        stream.next_out = output;
        stream.avail_out = (uInt)capacity;
        int result = deflate(&stream, last ? Z_FINISH : Z_SYNC_FLUSH);
        int done = last ? result == Z_STREAM_END : result == Z_OK && stream.avail_out > 0;
        if (done && stream.avail_in == 0) written = (long)(capacity - stream.avail_out);
    }
    deflateEnd(&stream);
    return written;
}

uint32_t cz_crc32(uint32_t crc, const void *data, size_t length) {
    return (uint32_t)crc32_z(crc, data, length);
}

uint32_t cz_crc32_combine(uint32_t crc1, uint32_t crc2, int64_t length2) {
    return (uint32_t)crc32_combine(crc1, crc2, (z_off_t)length2);
}

const char *cz_version(void) {
    return zlibVersion();
}
