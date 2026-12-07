//
//  commoncrypto.c
//  Modules
//
//  lrzip's MD5, AES and SHA-512 on Apple's CommonCrypto, compiled in place of
//  the copies lrzip carries: md5.c from GNU, aes.c and sha4.c from PolarSSL.
//  MacPacker ships none of their code. The functions are the ones lrzip's own
//  headers declare, and behave as lrzip relies on. CLrzip06's commoncrypto.c
//  compiles this file against lrzip 0.660's headers.
//

#define __STDC_WANT_LIB_EXT1__ 1 // memset_s
#include <stdio.h>
#include <string.h>
#include <CommonCrypto/CommonCryptor.h>
#include <CommonCrypto/CommonDigest.h>
#include "md5.h"
#include "aes.h"
#include "sha4.h"

// lrzip 0.7's gcm.c reads PolarSSL's AES round keys from aes_context when the
// compiler targets AES-NI; the context here holds the key alone.
#if defined(__AES__)
#error "lrzip's gcm.c would read AES round keys that this aes_context doesn't hold"
#endif

// Each state lives in the context lrzip allocates for it.
#define FITS(state, context) _Static_assert(sizeof(state) <= sizeof(context) \
    && _Alignof(state) <= _Alignof(context), #context " can't hold " #state)

// MD5: the checksum lrzip keeps of what it compresses.

FITS(CC_MD5_CTX, struct md5_ctx);

void md5_init_ctx(struct md5_ctx *ctx)
{
	CC_MD5_Init((CC_MD5_CTX *)ctx);
}

void md5_process_bytes(const void *buffer, size_t len, struct md5_ctx *ctx)
{
	const unsigned char *bytes = buffer;

	while (len > 0) { // CC_LONG is 32 bits
		CC_LONG n = len > 1u << 30 ? 1u << 30 : (CC_LONG)len;
		CC_MD5_Update((CC_MD5_CTX *)ctx, bytes, n);
		bytes += n;
		len -= n;
	}
}

void *md5_finish_ctx(struct md5_ctx *ctx, void *resbuf)
{
	CC_MD5_Final(resbuf, (CC_MD5_CTX *)ctx);
	return resbuf;
}

int md5_stream(FILE *stream, void *resblock)
{
	unsigned char buffer[32768];
	CC_MD5_CTX ctx;
	size_t n;

	CC_MD5_Init(&ctx);
	while ((n = fread(buffer, 1, sizeof(buffer), stream)) > 0)
		CC_MD5_Update(&ctx, buffer, (CC_LONG)n);
	if (ferror(stream))
		return 1;
	CC_MD5_Final(resblock, &ctx);
	return 0;
}

// SHA-512: the key lrzip makes of the password.

struct sha4_state {
	CC_SHA512_CTX ctx; // SHA-384 runs on the same
	int is384;
};

FITS(struct sha4_state, sha4_context);

void sha4_starts(sha4_context *ctx, int is384)
{
	struct sha4_state *state = (struct sha4_state *)ctx;

	state->is384 = is384;
	if (is384)
		CC_SHA384_Init(&state->ctx);
	else
		CC_SHA512_Init(&state->ctx);
}

void sha4_update(sha4_context *ctx, const unsigned char *input, int ilen)
{
	struct sha4_state *state = (struct sha4_state *)ctx;

	if (ilen <= 0)
		return;
	if (state->is384)
		CC_SHA384_Update(&state->ctx, input, (CC_LONG)ilen);
	else
		CC_SHA512_Update(&state->ctx, input, (CC_LONG)ilen);
}

void sha4_finish(sha4_context *ctx, unsigned char output[64])
{
	struct sha4_state *state = (struct sha4_state *)ctx;

	if (state->is384)
		CC_SHA384_Final(output, &state->ctx);
	else
		CC_SHA512_Final(output, &state->ctx);
}

void sha4(const unsigned char *input, int ilen, unsigned char output[64], int is384)
{
	sha4_context ctx;

	sha4_starts(&ctx, is384);
	sha4_update(&ctx, input, ilen);
	sha4_finish(&ctx, output);
	memset_s(&ctx, sizeof(ctx), 0, sizeof(ctx));
}

// lrzip 0.7's PBKDF2: HMAC-SHA512 of 64 bytes, from the states after the inner
// and the outer key pad.
void sha4_hmac64(const sha4_context *inner, const sha4_context *outer,
		 const unsigned char input[64], unsigned char output[64])
{
	sha4_context ctx = *inner;
	unsigned char hash[64];

	sha4_update(&ctx, input, 64);
	sha4_finish(&ctx, hash);
	ctx = *outer;
	sha4_update(&ctx, hash, 64);
	sha4_finish(&ctx, output);
	memset_s(&ctx, sizeof(ctx), 0, sizeof(ctx));
	memset_s(hash, sizeof(hash), 0, sizeof(hash));
}

// AES: what lrzip encrypts with, CBC in lrzip 0.6's format and GCM in 0.7's,
// whose gcm.c encrypts block by block.

struct aes_state {
	int length;
	unsigned char key[32];
};

FITS(struct aes_state, aes_context);

static int aes_setkey(aes_context *ctx, const unsigned char *key, int keysize)
{
	struct aes_state *state = (struct aes_state *)ctx;

	if (keysize != 128 && keysize != 192 && keysize != 256)
		return POLARSSL_ERR_AES_INVALID_KEY_LENGTH;
	state->length = keysize / 8;
	memcpy(state->key, key, state->length);
	return 0;
}

int aes_setkey_enc(aes_context *ctx, const unsigned char *key, int keysize)
{
	return aes_setkey(ctx, key, keysize);
}

int aes_setkey_dec(aes_context *ctx, const unsigned char *key, int keysize)
{
	return aes_setkey(ctx, key, keysize);
}

int aes_crypt_ecb(aes_context *ctx, int mode, const unsigned char input[16], unsigned char output[16])
{
	const struct aes_state *state = (const struct aes_state *)ctx;
	unsigned char block[16];
	size_t moved;

	// CommonCrypto's block modes don't work in place
	memcpy(block, input, 16);
	// ponytail: a cryptor for every block gcm.c asks for, and MacPacker never
	// locks or unlocks a file with lrzip. Keep one per key if that changes.
	return CCCrypt(mode == AES_ENCRYPT ? kCCEncrypt : kCCDecrypt, kCCAlgorithmAES, kCCOptionECBMode,
		       state->key, state->length, NULL, block, 16, output, 16, &moved) == kCCSuccess ? 0 : -1;
}

int aes_crypt_cbc(aes_context *ctx, int mode, long long int length, unsigned char iv[16],
		  const unsigned char *input, unsigned char *output)
{
	const struct aes_state *state = (const struct aes_state *)ctx;
	unsigned char next[16], chunk[4096];
	CCCryptorRef cryptor;
	long long int done;
	size_t moved;

	if (length % 16)
		return POLARSSL_ERR_AES_INVALID_INPUT_LENGTH;
	if (length <= 0)
		return 0;
	// iv ends as the last block of ciphertext, as lrzip chains its calls: when
	// decrypting in place, that block is overwritten
	if (mode == AES_DECRYPT)
		memcpy(next, input + length - 16, 16);
	if (CCCryptorCreate(mode == AES_ENCRYPT ? kCCEncrypt : kCCDecrypt, kCCAlgorithmAES, 0,
			    state->key, state->length, iv, &cryptor) != kCCSuccess)
		return -1;
	// a chunk at a time: CommonCrypto's CBC doesn't work in place
	for (done = 0; done < length; done += sizeof(chunk)) {
		size_t n = length - done < (long long int)sizeof(chunk) ? (size_t)(length - done) : sizeof(chunk);

		if (CCCryptorUpdate(cryptor, input + done, n, chunk, sizeof(chunk), &moved) != kCCSuccess || moved != n) {
			CCCryptorRelease(cryptor);
			return -1;
		}
		memcpy(output + done, chunk, n);
	}
	CCCryptorRelease(cryptor);
	memcpy(iv, mode == AES_ENCRYPT ? output + length - 16 : next, 16);
	return 0;
}
