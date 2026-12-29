// snappy's C API, as the Snappy engine reads and writes .sz with it, the
// CRC-32C its framing format checks each chunk with, and snappy's version.
#include "../vendor/snappy/snappy-c.h"
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// The CRC-32C (Castagnoli) of `length` bytes at `data`, as RFC 3720 defines it.
uint32_t csnappy_crc32c(const void *data, size_t length);

/// SNAPPY_VERSION: the major version in bits 16 and up, the minor in 8 to 15,
/// the patch level in 0 to 7.
int csnappy_version(void);

#ifdef __cplusplus
}
#endif
