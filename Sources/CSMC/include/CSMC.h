#ifndef CSMC_H
#define CSMC_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Minimal AppleSMC client for Apple Silicon Macs.
 *
 * Reading works as a normal user. Writing (fan control) requires root,
 * which is why the privileged helper exists.
 */

typedef struct CSMCConnection CSMCConnection;

CSMCConnection *smc_open(void);
void smc_close(CSMCConnection *conn);

int smc_key_count(CSMCConnection *conn);

/*
 * Enumerate SMC keys.
 * out_keys must have room for max_keys * 5 bytes. Each key is 4 ASCII
 * characters followed by a NUL terminator.
 * Returns the number of keys written.
 */
int smc_list_keys(CSMCConnection *conn, char *out_keys, int max_keys);

/*
 * Read a key (key info + value).
 *   type      optional, at least 5 bytes; receives the NUL-terminated 4-char type.
 *   out       optional, at least 32 bytes; receives the raw value bytes.
 *   out_size  optional; receives the value size (0 if the key does not exist).
 * Returns 0 on success, non-zero on IOKit / validation error.
 */
int smc_read_key(CSMCConnection *conn, const char *key, char *type,
                 uint8_t *out, uint32_t *out_size);

/*
 * Write raw bytes to a key. The key's current data size must match.
 * Returns 0 on success, non-zero on error.
 */
int smc_write_bytes(CSMCConnection *conn, const char *key,
                    const uint8_t *data, uint32_t size);

/* Decode a 4-byte SMC float (type "flt ") into a double. Returns 0 on success. */
int smc_decode_float(const uint8_t *bytes, uint32_t size, double *out);

/* Human readable error text; buf must be at least 64 bytes. */
const char *smc_error_string(int code, char *buf, size_t len);

#ifdef __cplusplus
}
#endif

#endif /* CSMC_H */
