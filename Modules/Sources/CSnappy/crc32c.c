//
//  crc32c.c
//  Modules
//
//  The CRC-32C (Castagnoli) that snappy's framing format checks each chunk
//  with: snappy's library has none. Both of MacPacker's architectures compute
//  it in hardware: arm64 with its CRC32 instructions, x86_64 with SSE 4.2,
//  which every Intel Mac macOS 14 runs on has.
//

#include <string.h>
#include "CSnappy.h"

#if defined(__ARM_FEATURE_CRC32)
#include <arm_acle.h>
#define CRC64(crc, word) __crc32cd(crc, word)
#define CRC8(crc, byte) __crc32cb(crc, byte)
#define CRC_TARGET
#elif defined(__x86_64__)
#include <nmmintrin.h>
#define CRC64(crc, word) (uint32_t)_mm_crc32_u64(crc, word)
#define CRC8(crc, byte) _mm_crc32_u8(crc, byte)
#define CRC_TARGET __attribute__((target("sse4.2")))
#else
#error "no CRC-32C instructions for this architecture"
#endif

CRC_TARGET uint32_t csnappy_crc32c(const void *data, size_t length)
{
	const unsigned char *bytes = data;
	uint32_t crc = 0xFFFFFFFFu;

	for (; length >= 8; bytes += 8, length -= 8) {
		uint64_t word;

		memcpy(&word, bytes, 8);
		crc = CRC64(crc, word);
	}
	for (; length > 0; bytes++, length--)
		crc = CRC8(crc, *bytes);
	return ~crc;
}
