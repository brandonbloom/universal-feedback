#include "CUFB.h"
#include <zlib.h>

uint32_t ufb_crc32(const void *data, size_t length) {
    return (uint32_t)crc32(0, data, (uInt)length);
}

#ifdef __linux__
#include <openssl/sha.h>

int ufb_sha256(const void *data, size_t length, unsigned char *digest) {
    return SHA256(data, length, digest) != NULL;
}
#endif
