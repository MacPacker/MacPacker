//
//  lzoconf.h
//  Modules
//
//  What lrzip takes from LZO's <lzo/lzoconf.h> and <lzo/lzo1x.h>, without LZO:
//  MacPacker leaves LZO out until its author's App Store permission is in
//  (#228). lrzip, a pristine submodule, includes both headers and finds these;
//  ../../nolzo.c implements the three functions as failures.
//

#ifndef MACPACKER_NOLZO_LZOCONF_H
#define MACPACKER_NOLZO_LZOCONF_H

// as LZO's own includes them: lrzip 0.660's stream.c takes INT_MAX from here
#include <limits.h>
#include <stddef.h>

typedef size_t lzo_uint;
typedef unsigned char *lzo_bytep;

#define LZO_E_OK 0
#define LZO_E_ERROR (-1)
#define LZO1X_1_MEM_COMPRESS 1

int lzo_init(void);
int lzo1x_1_compress(const unsigned char *src, lzo_uint src_len,
                     unsigned char *dst, lzo_uint *dst_len, void *wrkmem);
int lzo1x_decompress_safe(const unsigned char *src, lzo_uint src_len,
                          unsigned char *dst, lzo_uint *dst_len, void *wrkmem);

#endif
