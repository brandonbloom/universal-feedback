#include <stdint.h>
#include <stddef.h>

uint32_t ufb_crc32(const void *data, size_t length);
#ifdef __linux__
int ufb_sha256(const void *data, size_t length, unsigned char *digest);
#endif
