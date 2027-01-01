//
//  nolzo.c
//  Modules
//
//  The three LZO functions lrzip calls, without LZO: MacPacker leaves LZO out
//  until its author's App Store permission is in (#228). lrzip uses LZO only
//  for `lrzip -l`, which MacPacker never passes, and to read what `-l` wrote:
//  that fails, saying so in a line `LrzipCodec` looks for. The declarations are
//  nolzo/lzo/lzoconf.h. CLrzip06's nolzo.c compiles this file too.
//

#include <stdio.h>
#include <lzo/lzoconf.h>

// writing with -l stops here, before anything is written
int lzo_init(void) {
    return LZO_E_ERROR;
}

// not reached past lzo_init; if it were, the block would be kept as it is
int lzo1x_1_compress(const unsigned char *src, lzo_uint src_len,
                     unsigned char *dst, lzo_uint *dst_len, void *wrkmem) {
    *dst_len = src_len;
    return LZO_E_ERROR;
}

int lzo1x_decompress_safe(const unsigned char *src, lzo_uint src_len,
                          unsigned char *dst, lzo_uint *dst_len, void *wrkmem) {
    fputs("MacPacker's lrzip has no LZO\n", stderr);
    return LZO_E_ERROR;
}
