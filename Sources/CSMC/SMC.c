#include "CSMC.h"

#include <IOKit/IOKitLib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/*
 * Wire format of the AppleSMC user client. This layout matches the
 * classic smc-command tool and has been verified against this machine's
 * AppleSMC service (macOS 27, Apple M1 Max).
 */
typedef struct {
    uint8_t major;
    uint8_t minor;
    uint8_t build;
    uint8_t reserved;
    uint16_t release;
} SMCVersion;

typedef struct {
    uint16_t version;
    uint16_t length;
    uint32_t cpuPLimit;
    uint32_t gpuPLimit;
    uint32_t memPLimit;
} SMCPLimitData;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType;
    uint8_t dataAttributes;
} SMCKeyInfoData;

typedef struct {
    uint32_t key;
    SMCVersion vers;
    SMCPLimitData pLimitData;
    SMCKeyInfoData keyInfo;
    uint8_t result;
    uint8_t status;
    uint8_t data8;
    uint32_t data32;
    uint8_t bytes[32];
} SMCKeyData;

enum {
    KERNEL_INDEX_SMC = 2,
    SMC_CMD_READ_BYTES = 5,
    SMC_CMD_WRITE_BYTES = 6,
    SMC_CMD_READ_INDEX = 8,
    SMC_CMD_READ_KEYINFO = 9,
};

struct CSMCConnection {
    io_connect_t conn;
    int valid;
};

static uint32_t key_to_u32(const char *key) {
    return ((uint32_t)(uint8_t)key[0] << 24) |
           ((uint32_t)(uint8_t)key[1] << 16) |
           ((uint32_t)(uint8_t)key[2] << 8) |
           (uint32_t)(uint8_t)key[3];
}

static kern_return_t smc_call(CSMCConnection *c, SMCKeyData *in, SMCKeyData *out) {
    size_t out_size = sizeof(SMCKeyData);
    return IOConnectCallStructMethod(c->conn, KERNEL_INDEX_SMC,
                                     in, sizeof(SMCKeyData),
                                     out, &out_size);
}

CSMCConnection *smc_open(void) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                       IOServiceMatching("AppleSMC"));
    if (!service) {
        return NULL;
    }
    CSMCConnection *c = calloc(1, sizeof(*c));
    if (!c) {
        IOObjectRelease(service);
        return NULL;
    }
    kern_return_t kr = IOServiceOpen(service, mach_task_self(), 0, &c->conn);
    IOObjectRelease(service);
    if (kr != KERN_SUCCESS) {
        free(c);
        return NULL;
    }
    c->valid = 1;
    return c;
}

void smc_close(CSMCConnection *conn) {
    if (!conn) {
        return;
    }
    if (conn->valid) {
        IOServiceClose(conn->conn);
        conn->valid = 0;
    }
    free(conn);
}

int smc_read_key(CSMCConnection *conn, const char *key, char *type,
                 uint8_t *out, uint32_t *out_size) {
    if (!conn || !conn->valid || !key || strlen(key) != 4) {
        return -2;
    }
    if (out_size) {
        *out_size = 0;
    }

    SMCKeyData in;
    SMCKeyData o;
    memset(&in, 0, sizeof(in));
    memset(&o, 0, sizeof(o));
    in.key = key_to_u32(key);
    in.data8 = SMC_CMD_READ_KEYINFO;

    kern_return_t kr = smc_call(conn, &in, &o);
    if (kr != KERN_SUCCESS) {
        return (int)kr;
    }

    uint32_t data_size = o.keyInfo.dataSize;
    if (type) {
        uint32_t t = o.keyInfo.dataType;
        type[0] = (char)(t >> 24);
        type[1] = (char)(t >> 16);
        type[2] = (char)(t >> 8);
        type[3] = (char)t;
        type[4] = '\0';
    }
    if (out_size) {
        *out_size = data_size;
    }
    if (data_size == 0) {
        return 0;
    }
    if (data_size > 32) {
        return -3;
    }

    memset(&in, 0, sizeof(in));
    memset(&o, 0, sizeof(o));
    in.key = key_to_u32(key);
    in.keyInfo.dataSize = data_size;
    in.data8 = SMC_CMD_READ_BYTES;

    kr = smc_call(conn, &in, &o);
    if (kr != KERN_SUCCESS) {
        return (int)kr;
    }
    if (out) {
        memcpy(out, o.bytes, data_size);
    }
    return 0;
}

int smc_key_count(CSMCConnection *conn) {
    uint8_t buf[32];
    uint32_t size = 0;
    int rc = smc_read_key(conn, "#KEY", NULL, buf, &size);
    if (rc != 0 || size != 4) {
        return 0;
    }
    uint32_t count = ((uint32_t)buf[0] << 24) |
                     ((uint32_t)buf[1] << 16) |
                     ((uint32_t)buf[2] << 8) |
                     (uint32_t)buf[3];
    return (int)count;
}

int smc_list_keys(CSMCConnection *conn, char *out_keys, int max_keys) {
    if (!conn || !conn->valid || !out_keys || max_keys <= 0) {
        return 0;
    }
    int count = smc_key_count(conn);
    if (count > max_keys) {
        count = max_keys;
    }
    int written = 0;
    for (int i = 0; i < count; i++) {
        SMCKeyData in;
        SMCKeyData o;
        memset(&in, 0, sizeof(in));
        memset(&o, 0, sizeof(o));
        in.data8 = SMC_CMD_READ_INDEX;
        in.data32 = (uint32_t)i;
        kern_return_t kr = smc_call(conn, &in, &o);
        if (kr != KERN_SUCCESS) {
            continue;
        }
        uint32_t k = o.key;
        char chars[4] = {
            (char)(k >> 24), (char)(k >> 16), (char)(k >> 8), (char)k
        };
        int printable = 1;
        for (int j = 0; j < 4; j++) {
            unsigned char ch = (unsigned char)chars[j];
            if (ch < 32 || ch > 126) {
                printable = 0;
                break;
            }
        }
        if (!printable) {
            continue;
        }
        char *dst = out_keys + (size_t)written * 5;
        memcpy(dst, chars, 4);
        dst[4] = '\0';
        written++;
    }
    return written;
}

int smc_write_bytes(CSMCConnection *conn, const char *key,
                    const uint8_t *data, uint32_t size) {
    if (!conn || !conn->valid || !key || strlen(key) != 4 || !data ||
        size == 0 || size > 32) {
        return -2;
    }

    /* Verify the key's current size so we never write a mismatched value. */
    SMCKeyData in;
    SMCKeyData o;
    memset(&in, 0, sizeof(in));
    memset(&o, 0, sizeof(o));
    in.key = key_to_u32(key);
    in.data8 = SMC_CMD_READ_KEYINFO;
    kern_return_t kr = smc_call(conn, &in, &o);
    if (kr != KERN_SUCCESS) {
        return (int)kr;
    }
    if (o.keyInfo.dataSize != size) {
        return -4;
    }

    memset(&in, 0, sizeof(in));
    memset(&o, 0, sizeof(o));
    in.key = key_to_u32(key);
    in.data8 = SMC_CMD_WRITE_BYTES;
    in.keyInfo.dataSize = size;
    memcpy(in.bytes, data, size);

    kr = smc_call(conn, &in, &o);
    if (kr != KERN_SUCCESS) {
        return (int)kr;
    }
    return 0;
}

int smc_decode_float(const uint8_t *bytes, uint32_t size, double *out) {
    if (!bytes || !out || size != 4) {
        return -1;
    }
    float f = 0.0f;
    memcpy(&f, bytes, 4);
    *out = (double)f;
    return 0;
}

const char *smc_error_string(int code, char *buf, size_t len) {
    if (!buf || len == 0) {
        return "";
    }
    switch (code) {
        case 0:
            snprintf(buf, len, "ok");
            break;
        case -2:
            snprintf(buf, len, "invalid argument");
            break;
        case -3:
            snprintf(buf, len, "value too large");
            break;
        case -4:
            snprintf(buf, len, "value size mismatch");
            break;
        case -5:
            snprintf(buf, len, "SMC rejected write");
            break;
        default:
            if ((unsigned)code == (unsigned)kIOReturnNotPrivileged) {
                snprintf(buf, len, "not privileged");
            } else if ((unsigned)code == (unsigned)kIOReturnNotFound) {
                snprintf(buf, len, "not found");
            } else if ((unsigned)code == (unsigned)kIOReturnBadArgument) {
                snprintf(buf, len, "bad argument");
            } else {
                snprintf(buf, len, "error 0x%08x", (unsigned)code);
            }
            break;
    }
    return buf;
}
