/*
 * local.dannyfantom.helper
 *
 * Small root daemon that performs the privileged SMC fan writes for the
 * Danny Fantom app. It listens on a Unix domain socket that is only
 * accessible to root and the admin group (the app runs as an admin user).
 *
 * Protocol: one text command per line, one line response.
 *   PING                       -> OK pong
 *   VERSION                    -> OK <version>
 *   READ <key>                 -> OK <size> <hexbytes>
 *   SETFAN <index> <rpm>       -> OK <applied rpm>   (sets FnMd=1, then FnTg)
 *   AUTOFAN <index>            -> OK                 (sets FnMd=0)
 *   DETACH                     -> OK                 (leave fans as they are)
 *
 * Safety:
 *   - Only fan mode/target keys can be written, with size/type checks and
 *     RPM clamping to the fan's SMC min/max.
 *   - If the controlling process dies without resetting its fans, the
 *     daemon notices the dead PID and returns those fans to automatic.
 *   - On termination the daemon returns any fans it controls to automatic.
 */

#include "CSMC.h"

#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#define HELPER_VERSION "1.0.0"
#define MAX_FANS 10
#define DEFAULT_SOCKET_PATH "/var/run/local.dannyfantom.sock"
#define ADMIN_GID 80

static CSMCConnection *g_smc = NULL;
static volatile sig_atomic_t g_stop = 0;
static int g_listen_fd = -1;
static const char *g_socket_path = NULL;
static uint32_t g_controlled_mask = 0;
static pid_t g_owner_pid = 0;

static void log_msg(const char *fmt, ...) {
    char ts[32];
    time_t now = time(NULL);
    struct tm tmv;
    localtime_r(&now, &tmv);
    strftime(ts, sizeof(ts), "%Y-%m-%d %H:%M:%S", &tmv);
    fprintf(stderr, "[%s] dannyfantom-helper: ", ts);
    va_list ap;
    va_start(ap, fmt);
    vfprintf(stderr, fmt, ap);
    va_end(ap);
    fputc('\n', stderr);
    fflush(stderr);
}

static void on_signal(int sig) {
    (void)sig;
    g_stop = 1;
}

static int fan_key(char out[5], int fan, const char *suffix) {
    int n = snprintf(out, 5, "F%d%s", fan, suffix);
    return n == 4;
}

static int fan_count(void) {
    if (!g_smc) {
        return 0;
    }
    char key[] = "FNum";
    char type[5] = {0};
    uint8_t buf[32];
    uint32_t size = 0;
    if (smc_read_key(g_smc, key, type, buf, &size) != 0 || size != 1) {
        return 0;
    }
    uint8_t n = buf[0];
    if (n > MAX_FANS) {
        n = MAX_FANS;
    }
    return (int)n;
}

static int read_flt(const char *key, float *value) {
    char type[5] = {0};
    uint8_t buf[32];
    uint32_t size = 0;
    int rc = smc_read_key(g_smc, key, type, buf, &size);
    if (rc != 0 || size != 4 || strncmp(type, "flt", 3) != 0) {
        return -1;
    }
    memcpy(value, buf, 4);
    return 0;
}

static int write_u8(const char *key, uint8_t value) {
    return smc_write_bytes(g_smc, key, &value, 1);
}

static int write_flt(const char *key, float value) {
    uint8_t buf[4];
    memcpy(buf, &value, 4);
    return smc_write_bytes(g_smc, key, buf, 4);
}

static void reset_mask_fans(void) {
    if (!g_smc) {
        return;
    }
    int count = fan_count();
    for (int i = 0; i < count; i++) {
        if (g_controlled_mask & (1u << i)) {
            char key[5];
            if (fan_key(key, i, "Md")) {
                (void)write_u8(key, 0);
            }
        }
    }
    g_controlled_mask = 0;
    g_owner_pid = 0;
}

static void check_owner(void) {
    if (g_owner_pid <= 1) {
        return;
    }
    if (kill(g_owner_pid, 0) != 0 && errno == ESRCH) {
        log_msg("controller pid %d exited; resetting controlled fans to automatic",
                (int)g_owner_pid);
        reset_mask_fans();
    }
}

static void handle_setfan(int fan, double rpm, pid_t peer, char *resp,
                          size_t resp_len) {
    int count = fan_count();
    if (fan < 0 || fan >= count) {
        snprintf(resp, resp_len, "ERR fan index out of range");
        return;
    }
    if (!isfinite(rpm)) {
        snprintf(resp, resp_len, "ERR invalid rpm");
        return;
    }

    char k_mn[5], k_mx[5], k_md[5], k_tg[5];
    if (!fan_key(k_mn, fan, "Mn") || !fan_key(k_mx, fan, "Mx") ||
        !fan_key(k_md, fan, "Md") || !fan_key(k_tg, fan, "Tg")) {
        snprintf(resp, resp_len, "ERR bad fan key");
        return;
    }

    float mn = 0.0f, mx = 0.0f;
    if (read_flt(k_mn, &mn) != 0 || read_flt(k_mx, &mx) != 0) {
        snprintf(resp, resp_len, "ERR cannot read fan limits");
        return;
    }
    if (!(mn >= 0.0f) || !(mx > 0.0f) || mx < mn) {
        snprintf(resp, resp_len, "ERR invalid fan limits");
        return;
    }

    double lo = (double)mn;
    double hi = (double)mx;
    if (rpm < lo) {
        rpm = lo;
    }
    if (rpm > hi) {
        rpm = hi;
    }

    char errbuf[64];
    int rc = write_u8(k_md, 1);
    if (rc != 0) {
        snprintf(resp, resp_len, "ERR failed to enable manual mode: %s",
                 smc_error_string(rc, errbuf, sizeof(errbuf)));
        return;
    }
    rc = write_flt(k_tg, (float)rpm);
    if (rc != 0) {
        (void)write_u8(k_md, 0);
        snprintf(resp, resp_len, "ERR failed to set target speed: %s",
                 smc_error_string(rc, errbuf, sizeof(errbuf)));
        return;
    }

    g_controlled_mask |= (1u << fan);
    if (peer > 0) {
        g_owner_pid = peer;
    }
    snprintf(resp, resp_len, "OK %.2f", rpm);
}

static void handle_autofan(int fan, char *resp, size_t resp_len) {
    int count = fan_count();
    if (fan < 0 || fan >= count) {
        snprintf(resp, resp_len, "ERR fan index out of range");
        return;
    }
    char key[5];
    if (!fan_key(key, fan, "Md")) {
        snprintf(resp, resp_len, "ERR bad fan key");
        return;
    }
    char errbuf[64];
    int rc = write_u8(key, 0);
    if (rc != 0) {
        snprintf(resp, resp_len, "ERR failed to reset fan to automatic: %s",
                 smc_error_string(rc, errbuf, sizeof(errbuf)));
        return;
    }
    g_controlled_mask &= ~(1u << fan);
    if (g_controlled_mask == 0) {
        g_owner_pid = 0;
    }
    snprintf(resp, resp_len, "OK");
}

static void handle_read(const char *key, char *resp, size_t resp_len) {
    if (strlen(key) != 4) {
        snprintf(resp, resp_len, "ERR key must be 4 characters");
        return;
    }
    char type[5] = {0};
    uint8_t buf[32];
    uint32_t size = 0;
    char errbuf[64];
    int rc = smc_read_key(g_smc, key, type, buf, &size);
    if (rc != 0) {
        snprintf(resp, resp_len, "ERR read failed: %s",
                 smc_error_string(rc, errbuf, sizeof(errbuf)));
        return;
    }
    if (size == 0 || size > 32) {
        snprintf(resp, resp_len, "ERR key not found");
        return;
    }
    char hex[65];
    for (uint32_t i = 0; i < size; i++) {
        snprintf(hex + i * 2, 3, "%02x", buf[i]);
    }
    hex[size * 2] = '\0';
    snprintf(resp, resp_len, "OK %u %s", (unsigned)size, hex);
}

static void handle_line(int fd, char *line, pid_t peer) {
    char resp[256];
    resp[0] = '\0';

    while (*line == ' ' || *line == '\t') {
        line++;
    }
    size_t len = strlen(line);
    while (len > 0 && (line[len - 1] == ' ' || line[len - 1] == '\t')) {
        line[--len] = '\0';
    }
    if (len == 0) {
        return;
    }

    if (strcmp(line, "PING") == 0) {
        snprintf(resp, sizeof(resp), "OK pong");
    } else if (strcmp(line, "VERSION") == 0) {
        snprintf(resp, sizeof(resp), "OK %s", HELPER_VERSION);
    } else if (strcmp(line, "DETACH") == 0) {
        g_controlled_mask = 0;
        g_owner_pid = 0;
        snprintf(resp, sizeof(resp), "OK detached");
    } else if (strncmp(line, "SETFAN ", 7) == 0) {
        int fan = -1;
        double rpm = 0.0;
        char extra = 0;
        if (sscanf(line + 7, "%d %lf %c", &fan, &rpm, &extra) != 2) {
            snprintf(resp, sizeof(resp), "ERR usage: SETFAN <index> <rpm>");
        } else {
            handle_setfan(fan, rpm, peer, resp, sizeof(resp));
        }
    } else if (strncmp(line, "AUTOFAN ", 8) == 0) {
        int fan = -1;
        char extra = 0;
        if (sscanf(line + 8, "%d %c", &fan, &extra) != 1) {
            snprintf(resp, sizeof(resp), "ERR usage: AUTOFAN <index>");
        } else {
            handle_autofan(fan, resp, sizeof(resp));
        }
    } else if (strncmp(line, "READ ", 5) == 0) {
        handle_read(line + 5, resp, sizeof(resp));
    } else {
        snprintf(resp, sizeof(resp), "ERR unknown command");
    }

    size_t rlen = strlen(resp);
    resp[rlen] = '\n';
    rlen++;
    ssize_t unused = send(fd, resp, rlen, 0);
    (void)unused;
}

static void handle_client(int fd, pid_t peer) {
    struct timeval tv;
    tv.tv_sec = 3;
    tv.tv_usec = 0;
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

    char buf[1024];
    size_t used = 0;
    for (;;) {
        if (used >= sizeof(buf) - 1) {
            const char *msg = "ERR line too long\n";
            ssize_t unused = send(fd, msg, strlen(msg), 0);
            (void)unused;
            break;
        }
        ssize_t n = recv(fd, buf + used, sizeof(buf) - 1 - used, 0);
        if (n <= 0) {
            break;
        }
        used += (size_t)n;
        buf[used] = '\0';

        char *start = buf;
        char *nl = NULL;
        while ((nl = strchr(start, '\n')) != NULL) {
            *nl = '\0';
            size_t l = strlen(start);
            if (l > 0 && start[l - 1] == '\r') {
                start[--l] = '\0';
            }
            if (l > 0) {
                handle_line(fd, start, peer);
            }
            start = nl + 1;
        }
        size_t rem = (size_t)(buf + used - start);
        if (rem > 0 && start != buf) {
            memmove(buf, start, rem);
        }
        used = rem;
    }
}

int main(int argc, char **argv) {
    (void)argc;
    (void)argv;

    signal(SIGPIPE, SIG_IGN);
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = on_signal;
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGHUP, &sa, NULL);

    const char *env_sock = getenv("DANNYFANTOM_HELPER_SOCKET");
    g_socket_path = (env_sock && *env_sock) ? env_sock : DEFAULT_SOCKET_PATH;

    g_smc = smc_open();
    if (!g_smc) {
        log_msg("SMCOpen failed");
        return 1;
    }

    g_listen_fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (g_listen_fd < 0) {
        log_msg("socket() failed: %s", strerror(errno));
        smc_close(g_smc);
        return 1;
    }

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    if (strlen(g_socket_path) >= sizeof(addr.sun_path)) {
        log_msg("socket path too long");
        close(g_listen_fd);
        smc_close(g_smc);
        return 1;
    }
    strlcpy(addr.sun_path, g_socket_path, sizeof(addr.sun_path));

    unlink(g_socket_path);
    if (bind(g_listen_fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        log_msg("bind(%s) failed: %s", g_socket_path, strerror(errno));
        close(g_listen_fd);
        smc_close(g_smc);
        return 1;
    }
    chmod(g_socket_path, 0660);
    if (geteuid() == 0) {
        (void)chown(g_socket_path, 0, ADMIN_GID);
    }
    if (listen(g_listen_fd, 8) != 0) {
        log_msg("listen() failed: %s", strerror(errno));
        close(g_listen_fd);
        unlink(g_socket_path);
        smc_close(g_smc);
        return 1;
    }

    log_msg("started v%s (uid=%d, fans=%d, socket=%s)", HELPER_VERSION,
            (int)geteuid(), fan_count(), g_socket_path);

    while (!g_stop) {
        struct pollfd pfd;
        pfd.fd = g_listen_fd;
        pfd.events = POLLIN;
        pfd.revents = 0;
        int pr = poll(&pfd, 1, 1000);
        if (pr > 0 && (pfd.revents & POLLIN)) {
            int cfd = accept(g_listen_fd, NULL, NULL);
            if (cfd >= 0) {
                pid_t peer = 0;
                socklen_t plen = sizeof(peer);
                if (getsockopt(cfd, SOL_LOCAL, LOCAL_PEERPID, &peer, &plen) != 0) {
                    peer = 0;
                }
                handle_client(cfd, peer);
                close(cfd);
            }
        }
        check_owner();
    }

    if (g_controlled_mask != 0) {
        log_msg("shutting down; resetting controlled fans to automatic");
        reset_mask_fans();
    }
    close(g_listen_fd);
    unlink(g_socket_path);
    smc_close(g_smc);
    g_smc = NULL;
    log_msg("stopped");
    return 0;
}
