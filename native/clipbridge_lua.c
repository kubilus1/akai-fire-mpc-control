/*
 * clipbridge_lua.c
 *
 * Optional native helper loaded by akaiFire.lua via package.loadlib().
 * Connects asynchronously on a dedicated pthread worker to MPC Clip Bridge
 * (/run/mpc-ext.sock, protocol v2) so MPC's UI/Lua thread never blocks.
 *
 * Zero link-time Lua dependency AND zero dlsym/lua_* symbol requirements:
 * uses standard Lua 5.4 lua_CFunction stack-return semantics for C -> Lua
 * snapshot streaming (fire_cb_rx_begin / fire_cb_rx) and 17 zero-arg token
 * functions (fire_cb_t0..t9, tc, ts, tm, tR, tS, tA, tE) for Lua -> C commands.
 * Still atomically writes <tmpdir>/akaifire_cb_snap.txt as a read-only debug
 * view over SSH.
 *
 * Environment overrides (used by host tests):
 *   MPC_EXT_SOCK   - Unix domain stream socket path (default /run/mpc-ext.sock)
 *   FIRE_CB_TMPDIR - Directory for IPC fallback files (default /tmp)
 */

#define _GNU_SOURCE
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <poll.h>
#include <pthread.h>
#include <sound/asequencer.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#define CB_DEFAULT_SOCK    "/run/mpc-ext.sock"
#define CB_DEFAULT_TMPDIR  "/tmp"
#define CB_SNAP_BUF_SIZE   65536
#define CB_CMD_BUF_SIZE    32768
#define CB_LINE_BUF_SIZE   1024
#define CB_MAX_SNAP_NOTES  2048
#define CB_MAX_BATCH_NOTES 512
#define CB_CONNECT_MS      800
#define CB_IO_TIMEOUT_MS   1500
#define CB_POLL_SLICE_MS   50
#define CB_OFFLINE_WAIT_MS 2000
#define CB_ACTIVE_POLL_MS  250
#define CB_IDLE_POLL_MS    1500
#define CB_CMD_QUEUE_CAP   8
#define CB_MIDI_RING_CAP   32
#define CB_MIDI_RX_BUF_SIZE 512

#define CB_EXPORT __attribute__((visibility("default")))

typedef struct {
    uint8_t note;
    uint8_t vel;
} cb_midi_ev_t;

typedef struct {
    int64_t tick;
    int64_t len;
    int note;
    int vel;
    int prob;
} cb_note_t;

typedef struct {
    char *items[CB_CMD_QUEUE_CAP];
    size_t head;
    size_t tail;
    size_t count;
} cb_queue_t;

static pthread_mutex_t g_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_cv = PTHREAD_COND_INITIALIZER;
static int g_cv_init = 0;
static int g_running = 0;
static int g_stop = 0;
static pthread_t g_worker;

static char g_sock_path[256];
static char g_snap_path[320];
static char g_snap_tmp_path[336];
static char g_pid_path[336];
static int g_start_count = 0;
static int g_is_first_load = 1;

static cb_queue_t g_cmdq;
static int g_active = 0;
static uint32_t g_snap_seq = 0;
static uint32_t g_last_polled_seq = 0;
static char g_snap_buf[CB_SNAP_BUF_SIZE];
static size_t g_snap_len = 0;
static char g_prev_key[128];
static char g_prev_body[CB_SNAP_BUF_SIZE];

static char g_rx_buf[CB_SNAP_BUF_SIZE];
static size_t g_rx_len = 0;
static size_t g_rx_pos = 0;

static char g_tx_buf[CB_CMD_BUF_SIZE];
static size_t g_tx_len = 0;

/* Passive ALSA Sequencer MIDI input tap (controller-agnostic, works with or without Clip Bridge). */
static pthread_mutex_t g_midi_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_t g_midi_worker;
static int g_midi_running = 0;
static cb_midi_ev_t g_midi_ring[CB_MIDI_RING_CAP];
static size_t g_midi_head = 0;
static size_t g_midi_count = 0;
static char g_midi_rx_buf[CB_MIDI_RX_BUF_SIZE];
static size_t g_midi_rx_len = 0;
static size_t g_midi_rx_pos = 0;

static void init_paths(void) {
    const char *sock = getenv("MPC_EXT_SOCK");
    const char *tmp = getenv("FIRE_CB_TMPDIR");
    if (!sock || !sock[0]) {
        sock = CB_DEFAULT_SOCK;
    }
    if (!tmp || !tmp[0]) {
        tmp = CB_DEFAULT_TMPDIR;
    }
    snprintf(g_sock_path, sizeof(g_sock_path), "%s", sock);
    snprintf(g_snap_path, sizeof(g_snap_path), "%s/akaifire_cb_snap.txt", tmp);
    snprintf(g_snap_tmp_path, sizeof(g_snap_tmp_path), "%s/akaifire_cb_snap.txt.tmp", tmp);
    snprintf(g_pid_path, sizeof(g_pid_path), "%s/akaifire_cb_pid.txt", tmp);
}

static int64_t now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + (int64_t)(ts.tv_nsec / 1000000);
}

static void write_snap_file_atomic(const char *data, size_t len) {
    int fd = open(g_snap_tmp_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        return;
    }
    size_t off = 0;
    while (off < len) {
        ssize_t n = write(fd, data + off, len - off);
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            close(fd);
            unlink(g_snap_tmp_path);
            return;
        }
        off += (size_t)n;
    }
    close(fd);
    rename(g_snap_tmp_path, g_snap_path);
}

static void publish_snapshot(const char *body_after_seq, uint32_t cmd_ack,
                             int ready, uint32_t epoch, uint32_t rev,
                             int sel_col, int sel_row, int seq_mode, int64_t clip_len,
                             int force_publish) {
    char key[128];
    snprintf(key, sizeof(key), "%u,%d,%u,%u,%d,%d,%d,%" PRId64,
             cmd_ack, ready, epoch, rev, sel_col, sel_row, seq_mode, clip_len);

    if (!force_publish && strcmp(key, g_prev_key) == 0 && strcmp(body_after_seq, g_prev_body) == 0) {
        return;
    }
    snprintf(g_prev_key, sizeof(g_prev_key), "%s", key);
    snprintf(g_prev_body, sizeof(g_prev_body), "%s", body_after_seq);

    pthread_mutex_lock(&g_mu);
    g_snap_seq++;
    if (g_snap_seq == 0) {
        g_snap_seq = 1;
    }
    int n = snprintf(g_snap_buf, sizeof(g_snap_buf),
                     "V1,%u,%u,%d,%u,%u,%d,%d,%d,%" PRId64 "%s",
                     g_snap_seq, cmd_ack, ready, epoch, rev,
                     sel_col, sel_row, seq_mode, clip_len, body_after_seq);
    if (n > 0) {
        g_snap_len = (size_t)((n < (int)sizeof(g_snap_buf)) ? n : (int)sizeof(g_snap_buf) - 1);
    } else {
        g_snap_len = 0;
        g_snap_buf[0] = '\0';
    }
    write_snap_file_atomic(g_snap_buf, g_snap_len);
    pthread_mutex_unlock(&g_mu);
}

static void queue_clear_locked(void) {
    while (g_cmdq.count > 0) {
        free(g_cmdq.items[g_cmdq.head]);
        g_cmdq.items[g_cmdq.head] = NULL;
        g_cmdq.head = (g_cmdq.head + 1) % CB_CMD_QUEUE_CAP;
        g_cmdq.count--;
    }
}

static void queue_push_locked(const char *str, size_t len) {
    char *copy = (char *)malloc(len + 1);
    if (!copy) {
        return;
    }
    memcpy(copy, str, len);
    copy[len] = '\0';
    if (g_cmdq.count == CB_CMD_QUEUE_CAP) {
        free(g_cmdq.items[g_cmdq.head]);
        g_cmdq.head = (g_cmdq.head + 1) % CB_CMD_QUEUE_CAP;
        g_cmdq.count--;
    }
    g_cmdq.items[g_cmdq.tail] = copy;
    g_cmdq.tail = (g_cmdq.tail + 1) % CB_CMD_QUEUE_CAP;
    g_cmdq.count++;
}

static char *queue_pop_locked(void) {
    if (g_cmdq.count == 0) {
        return NULL;
    }
    char *s = g_cmdq.items[g_cmdq.head];
    g_cmdq.items[g_cmdq.head] = NULL;
    g_cmdq.head = (g_cmdq.head + 1) % CB_CMD_QUEUE_CAP;
    g_cmdq.count--;
    return s;
}

typedef struct {
    int fd;
    char in[4096];
    size_t in_off;
    size_t in_len;
} cb_conn_t;

static void conn_close(cb_conn_t *c) {
    if (c->fd >= 0) {
        close(c->fd);
        c->fd = -1;
    }
    c->in_off = 0;
    c->in_len = 0;
}

static int wait_fd(int fd, short events, int timeout_ms) {
    int64_t deadline = now_ms() + timeout_ms;
    for (;;) {
        int64_t rem = deadline - now_ms();
        if (rem <= 0) {
            return 0;
        }
        struct pollfd pfd;
        pfd.fd = fd;
        pfd.events = events;
        pfd.revents = 0;
        int rc = poll(&pfd, 1, (int)(rem > CB_POLL_SLICE_MS ? CB_POLL_SLICE_MS : rem));
        if (rc < 0) {
            if (errno == EINTR) {
                continue;
            }
            return -1;
        }
        if (rc > 0) {
            return (pfd.revents & (POLLERR | POLLHUP | POLLNVAL)) ? ((pfd.revents & POLLIN) ? 1 : -1) : 1;
        }
        pthread_mutex_lock(&g_mu);
        int stopping = g_stop;
        pthread_mutex_unlock(&g_mu);
        if (stopping) {
            return -1;
        }
    }
}

static int conn_open(cb_conn_t *c) {
    conn_close(c);
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
    if (fd < 0) {
        return -1;
    }
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    if (strlen(g_sock_path) >= sizeof(addr.sun_path)) {
        close(fd);
        return -1;
    }
    snprintf(addr.sun_path, sizeof(addr.sun_path), "%s", g_sock_path);

    int rc = connect(fd, (struct sockaddr *)&addr, sizeof(addr));
    if (rc < 0 && errno != EINPROGRESS) {
        close(fd);
        return -1;
    }
    if (rc < 0) {
        int w = wait_fd(fd, POLLOUT, CB_CONNECT_MS);
        if (w <= 0) {
            close(fd);
            return -1;
        }
        int so_err = 0;
        socklen_t slen = sizeof(so_err);
        if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &so_err, &slen) < 0 || so_err != 0) {
            close(fd);
            return -1;
        }
    }
    c->fd = fd;
    return 0;
}

static int conn_send_all(cb_conn_t *c, const char *buf, size_t len) {
    size_t off = 0;
    while (off < len) {
        int w = wait_fd(c->fd, POLLOUT, CB_IO_TIMEOUT_MS);
        if (w <= 0) {
            return -1;
        }
        ssize_t n = send(c->fd, buf + off, len - off, MSG_NOSIGNAL);
        if (n < 0) {
            if (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) {
                continue;
            }
            return -1;
        }
        if (n == 0) {
            return -1;
        }
        off += (size_t)n;
    }
    return 0;
}

static int conn_readline(cb_conn_t *c, char *line, size_t cap) {
    size_t used = 0;
    for (;;) {
        if (c->in_off == c->in_len) {
            int w = wait_fd(c->fd, POLLIN, CB_IO_TIMEOUT_MS);
            if (w <= 0) {
                return -1;
            }
            ssize_t got = recv(c->fd, c->in, sizeof(c->in), 0);
            if (got < 0) {
                if (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK) {
                    continue;
                }
                return -1;
            }
            if (got == 0) {
                return -1;
            }
            c->in_off = 0;
            c->in_len = (size_t)got;
        }
        char ch = c->in[c->in_off++];
        if (ch == '\n') {
            if (used > 0 && line[used - 1] == '\r') {
                used--;
            }
            line[used] = '\0';
            return 0;
        }
        if (used + 1 < cap) {
            line[used++] = ch;
        }
    }
}

static int kv_find_i64(const char *line, const char *key, int64_t *out) {
    size_t klen = strlen(key);
    const char *p = line;
    while ((p = strstr(p, key)) != NULL) {
        if ((p == line || p[-1] == ' ') && p[klen] == '=') {
            const char *v = p + klen + 1;
            char *end = NULL;
            errno = 0;
            intmax_t num = strtoimax(v, &end, 10);
            if (errno == 0 && end != v && (*end == ' ' || *end == '\0')) {
                *out = (int64_t)num;
                return 1;
            }
        }
        p += klen;
    }
    return 0;
}

static int do_hello(cb_conn_t *c, int *ready, uint32_t *epoch, uint32_t *rev,
                    int *sel_col, int *sel_row, int *seq_mode) {
    if (conn_send_all(c, "HELLO\n", 6) < 0) {
        return -1;
    }
    char line[CB_LINE_BUF_SIZE];
    if (conn_readline(c, line, sizeof(line)) < 0) {
        return -1;
    }
    if (strncmp(line, "OK ", 3) != 0) {
        return -1;
    }
    int64_t v = 0;
    *ready = kv_find_i64(line, "ready", &v) ? (int)(v != 0) : 0;
    *epoch = kv_find_i64(line, "epoch", &v) ? (uint32_t)v : 0;
    *rev = kv_find_i64(line, "rev", &v) ? (uint32_t)v : 0;
    *sel_col = kv_find_i64(line, "sel_col", &v) ? (int)v : -1;
    *sel_row = kv_find_i64(line, "sel_row", &v) ? (int)v : -1;
    *seq_mode = kv_find_i64(line, "seq_mode", &v) ? (int)(v != 0) : 0;
    return 0;
}

static int do_list_clip_len(cb_conn_t *c, int sel_col, int sel_row, int64_t *out_len) {
    *out_len = 0;
    if (conn_send_all(c, "LIST\n", 5) < 0) {
        return -1;
    }
    char line[CB_LINE_BUF_SIZE];
    for (;;) {
        if (conn_readline(c, line, sizeof(line)) < 0) {
            return -1;
        }
        if (strncmp(line, "END", 3) == 0) {
            return 0;
        }
        if (strncmp(line, "ERR ", 4) == 0) {
            return 0;
        }
        if (strncmp(line, "CLIP ", 5) == 0) {
            int64_t col = -1, row = -1, len = 0;
            if (kv_find_i64(line, "col", &col) && kv_find_i64(line, "row", &row) &&
                col == sel_col && row == sel_row && kv_find_i64(line, "len", &len)) {
                *out_len = len;
            }
        }
    }
}

static int do_read_notes(cb_conn_t *c, int col, int row, char *out_body, size_t out_cap) {
    out_body[0] = '\0';
    if (col < 0 || row < 0) {
        return 0;
    }
    char req[64];
    int rlen = snprintf(req, sizeof(req), "READ %d %d\n", col, row);
    if (rlen <= 0 || conn_send_all(c, req, (size_t)rlen) < 0) {
        return -1;
    }
    size_t used = 0;
    int note_count = 0;
    char line[CB_LINE_BUF_SIZE];
    for (;;) {
        if (conn_readline(c, line, sizeof(line)) < 0) {
            return -1;
        }
        if (strncmp(line, "END", 3) == 0) {
            return 0;
        }
        if (strncmp(line, "ERR ", 4) == 0) {
            /* Missing clip is not fatal: publish empty note list. */
            out_body[0] = '\0';
            return 0;
        }
        if (strncmp(line, "NOTE ", 5) == 0 && note_count < CB_MAX_SNAP_NOTES) {
            int64_t tick = 0, note = 0, vel = 0, len = 0, prob = 100;
            if (kv_find_i64(line, "tick", &tick) &&
                kv_find_i64(line, "note", &note) &&
                kv_find_i64(line, "vel", &vel) &&
                kv_find_i64(line, "len", &len)) {
                (void)kv_find_i64(line, "prob", &prob);
                if (note >= 0 && note <= 127 && vel >= 1 && vel <= 127 && len >= 1 && tick >= 0) {
                    if (prob < 0) prob = 0;
                    if (prob > 100) prob = 100;
                    int w = snprintf(out_body + used, out_cap - used,
                                     ";%d,%" PRId64 ",%d,%" PRId64 ",%d",
                                     (int)note, tick, (int)vel, len, (int)prob);
                    if (w > 0 && used + (size_t)w < out_cap) {
                        used += (size_t)w;
                        note_count++;
                    }
                }
            }
        }
    }
}

static int do_sync_and_publish(cb_conn_t *c, uint32_t cmd_ack, int force_publish,
                               uint32_t *last_rev, int *last_col, int *last_row) {
    int ready = 0, sel_col = -1, sel_row = -1, seq_mode = 0;
    uint32_t epoch = 0, rev = 0;
    static char body[CB_SNAP_BUF_SIZE];
    body[0] = '\0';

    if (do_hello(c, &ready, &epoch, &rev, &sel_col, &sel_row, &seq_mode) < 0) {
        return -1;
    }
    int64_t clip_len = 0;
    if (ready && sel_col >= 0 && sel_row >= 0) {
        int changed = force_publish || rev != *last_rev || sel_col != *last_col || sel_row != *last_row;
        if (changed) {
            if (do_list_clip_len(c, sel_col, sel_row, &clip_len) < 0) {
                return -1;
            }
            if (do_read_notes(c, sel_col, sel_row, body, sizeof(body)) < 0) {
                return -1;
            }
            *last_rev = rev;
            *last_col = sel_col;
            *last_row = sel_row;
            publish_snapshot(body, cmd_ack, ready, epoch, rev, sel_col, sel_row, seq_mode, clip_len, force_publish);
        }
    } else {
        *last_rev = rev;
        *last_col = sel_col;
        *last_row = sel_row;
        publish_snapshot("", cmd_ack, ready, epoch, rev, sel_col, sel_row, seq_mode, 0, force_publish);
    }
    return 0;
}

static int do_replace_cmd(cb_conn_t *c, const char *cmd, uint32_t *out_cmd_id) {
    /* Format: REPLACE,<cmdId>,<col>,<row>,<del_note>,<t0>,<t1>,<epoch>,<N>;<note>,<tick>,<vel>,<len>,<prob>;... */
    uint32_t cmd_id = 0, epoch = 0;
    int col = 0, row = 0, del_note = -1, add_n = 0;
    int64_t t0 = 0, t1 = 0;
    const char *semi = strchr(cmd, ';');
    char hdr[256];
    size_t hlen = semi ? (size_t)(semi - cmd) : strlen(cmd);
    if (hlen >= sizeof(hdr)) {
        return 0;
    }
    memcpy(hdr, cmd, hlen);
    hdr[hlen] = '\0';

    if (sscanf(hdr, "REPLACE,%u,%d,%d,%d,%" SCNd64 ",%" SCNd64 ",%u,%d",
               &cmd_id, &col, &row, &del_note, &t0, &t1, &epoch, &add_n) != 8) {
        return 0;
    }
    *out_cmd_id = cmd_id;

    if (add_n < 0) add_n = 0;
    if (add_n > CB_MAX_BATCH_NOTES) add_n = CB_MAX_BATCH_NOTES;

    cb_note_t *notes = NULL;
    int actual_n = 0;
    if (add_n > 0 && semi) {
        notes = (cb_note_t *)calloc((size_t)add_n, sizeof(cb_note_t));
        if (!notes) {
            return 0;
        }
        const char *p = semi + 1;
        while (*p && actual_n < add_n) {
            const char *next = strchr(p, ';');
            size_t tlen = next ? (size_t)(next - p) : strlen(p);
            char tok[128];
            if (tlen > 0 && tlen < sizeof(tok)) {
                memcpy(tok, p, tlen);
                tok[tlen] = '\0';
                cb_note_t nt;
                nt.prob = 100;
                int parsed = sscanf(tok, "%d,%" SCNd64 ",%d,%" SCNd64 ",%d",
                                    &nt.note, &nt.tick, &nt.vel, &nt.len, &nt.prob);
                if (parsed >= 4 && nt.note >= 0 && nt.note <= 127 &&
                    nt.tick >= 0 && nt.vel >= 1 && nt.vel <= 127 && nt.len >= 1) {
                    if (nt.prob < 0) nt.prob = 0;
                    if (nt.prob > 100) nt.prob = 100;
                    notes[actual_n++] = nt;
                }
            }
            if (!next) {
                break;
            }
            p = next + 1;
        }
    }

    char req[256];
    int rlen = 0;
    if (epoch > 0) {
        rlen = snprintf(req, sizeof(req), "REPLACE %d %d %d %" PRId64 " %" PRId64 " %d if_epoch=%u\n",
                        col, row, del_note, t0, t1, actual_n, epoch);
    } else {
        rlen = snprintf(req, sizeof(req), "REPLACE %d %d %d %" PRId64 " %" PRId64 " %d\n",
                        col, row, del_note, t0, t1, actual_n);
    }
    int rc = 0;
    if (rlen <= 0 || conn_send_all(c, req, (size_t)rlen) < 0) {
        rc = -1;
    } else {
        for (int i = 0; i < actual_n; i++) {
            char nl[128];
            int nlen = snprintf(nl, sizeof(nl), "%d %" PRId64 " %d %" PRId64 " %d\n",
                                notes[i].note, notes[i].tick, notes[i].vel, notes[i].len, notes[i].prob);
            if (nlen <= 0 || conn_send_all(c, nl, (size_t)nlen) < 0) {
                rc = -1;
                break;
            }
        }
    }
    free(notes);
    if (rc < 0) {
        return -1;
    }

    char reply[CB_LINE_BUF_SIZE];
    if (conn_readline(c, reply, sizeof(reply)) < 0) {
        return -1;
    }
    return 0;
}

static void worker_wait_ms(int ms) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    ts.tv_sec += ms / 1000;
    ts.tv_nsec += (long)(ms % 1000) * 1000000L;
    if (ts.tv_nsec >= 1000000000L) {
        ts.tv_sec++;
        ts.tv_nsec -= 1000000000L;
    }
    pthread_mutex_lock(&g_mu);
    if (!g_stop && g_cmdq.count == 0) {
        pthread_cond_timedwait(&g_cv, &g_mu, &ts);
    }
    pthread_mutex_unlock(&g_mu);
}

static void *worker_main(void *arg) {
    (void)arg;
    cb_conn_t conn;
    memset(&conn, 0, sizeof(conn));
    conn.fd = -1;

    uint32_t cmd_ack = 0;
    uint32_t last_rev = 0;
    int last_col = -1;
    int last_row = -1;
    int published_offline = 0;
    int64_t next_poll_at = 0;

    for (;;) {
        pthread_mutex_lock(&g_mu);
        int stopping = g_stop;
        int active = g_active;
        char *cmd = queue_pop_locked();
        pthread_mutex_unlock(&g_mu);

        if (stopping) {
            free(cmd);
            break;
        }

        if (cmd != NULL && strncmp(cmd, "ACTIVE,", 7) == 0) {
            int val = (atoi(cmd + 7) != 0);
            pthread_mutex_lock(&g_mu);
            g_active = val;
            pthread_mutex_unlock(&g_mu);
            active = val;
            free(cmd);
            cmd = NULL;
            next_poll_at = 0;
        }

        if (conn.fd < 0) {
            if (conn_open(&conn) < 0) {
                if (cmd != NULL) {
                    if (strncmp(cmd, "SYNC,", 5) == 0) {
                        uint32_t cid = (uint32_t)strtoul(cmd + 5, NULL, 10);
                        if (cid > cmd_ack) cmd_ack = cid;
                    } else if (strncmp(cmd, "REPLACE,", 8) == 0) {
                        uint32_t cid = (uint32_t)strtoul(cmd + 8, NULL, 10);
                        if (cid > cmd_ack) cmd_ack = cid;
                    }
                    free(cmd);
                    cmd = NULL;
                }
                if (!published_offline) {
                    publish_snapshot("", cmd_ack, 0, 0, 0, -1, -1, 0, 0, 1);
                    published_offline = 1;
                }
                worker_wait_ms(CB_OFFLINE_WAIT_MS);
                continue;
            }
            published_offline = 0;
            last_rev = 0;
            last_col = -1;
            last_row = -1;
            next_poll_at = 0;
        }

        if (cmd != NULL) {
            int io_err = 0;
            if (strncmp(cmd, "SYNC,", 5) == 0) {
                uint32_t cid = (uint32_t)strtoul(cmd + 5, NULL, 10);
                if (cid > cmd_ack) cmd_ack = cid;
                io_err = do_sync_and_publish(&conn, cmd_ack, 1, &last_rev, &last_col, &last_row);
            } else if (strncmp(cmd, "REPLACE,", 8) == 0) {
                uint32_t cid = 0;
                io_err = do_replace_cmd(&conn, cmd, &cid);
                if (cid > cmd_ack) cmd_ack = cid;
                if (!io_err) {
                    io_err = do_sync_and_publish(&conn, cmd_ack, 1, &last_rev, &last_col, &last_row);
                }
            }
            free(cmd);
            cmd = NULL;
            if (io_err < 0) {
                conn_close(&conn);
                if (!published_offline) {
                    publish_snapshot("", cmd_ack, 0, 0, 0, -1, -1, 0, 0, 1);
                    published_offline = 1;
                }
                worker_wait_ms(CB_OFFLINE_WAIT_MS);
                continue;
            }
            next_poll_at = now_ms() + (active ? CB_ACTIVE_POLL_MS : CB_IDLE_POLL_MS);
            continue;
        }

        int64_t now = now_ms();
        if (now >= next_poll_at) {
            int io_err = do_sync_and_publish(&conn, cmd_ack, (last_rev == 0) ? 1 : 0, &last_rev, &last_col, &last_row);
            if (io_err < 0) {
                conn_close(&conn);
                if (!published_offline) {
                    publish_snapshot("", cmd_ack, 0, 0, 0, -1, -1, 0, 0, 1);
                    published_offline = 1;
                }
                worker_wait_ms(CB_OFFLINE_WAIT_MS);
                continue;
            }
            next_poll_at = now + (active ? CB_ACTIVE_POLL_MS : CB_IDLE_POLL_MS);
        }

        int wait_ms = (int)(next_poll_at - now_ms());
        if (wait_ms < 20) wait_ms = 20;
        if (wait_ms > 500) wait_ms = 500;
        worker_wait_ms(wait_ms);
    }

    conn_close(&conn);
    return NULL;
}

static int str_contains_ci(const char *haystack, const char *needle) {
    if (!haystack || !needle || !needle[0]) {
        return 0;
    }
    size_t nlen = strlen(needle);
    for (const char *h = haystack; *h; h++) {
        size_t i = 0;
        while (i < nlen && h[i] && tolower((unsigned char)h[i]) == tolower((unsigned char)needle[i])) {
            i++;
        }
        if (i == nlen) {
            return 1;
        }
    }
    return 0;
}

static int should_subscribe_midi_port(int self_client,
                                      const struct snd_seq_client_info *cinfo,
                                      const struct snd_seq_port_info *pinfo) {
    if (cinfo->client <= 0 || cinfo->client == self_client || cinfo->client >= 128) {
        return 0;
    }
    if (cinfo->type != KERNEL_CLIENT) {
        return 0;
    }
    if (str_contains_ci(cinfo->name, "FL STUDIO FIRE") || str_contains_ci(cinfo->name, "Akai Fire")) {
        return 0;
    }
    if (str_contains_ci(pinfo->name, "MPC Public") || str_contains_ci(pinfo->name, "MPC Private")) {
        return 0;
    }
    unsigned int need = SNDRV_SEQ_PORT_CAP_READ | SNDRV_SEQ_PORT_CAP_SUBS_READ;
    if ((pinfo->capability & need) != need) {
        return 0;
    }
    if (pinfo->capability & SNDRV_SEQ_PORT_CAP_NO_EXPORT) {
        return 0;
    }
    return 1;
}

static void midi_subscribe(int fd, int src_client, int src_port, int dst_client, int dst_port) {
    struct snd_seq_port_subscribe sub;
    memset(&sub, 0, sizeof(sub));
    sub.sender.client = (unsigned char)src_client;
    sub.sender.port = (unsigned char)src_port;
    sub.dest.client = (unsigned char)dst_client;
    sub.dest.port = (unsigned char)dst_port;
    ioctl(fd, SNDRV_SEQ_IOCTL_SUBSCRIBE_PORT, &sub);
}

static void midi_push_noteon(uint8_t note, uint8_t vel) {
    pthread_mutex_lock(&g_midi_mu);
    if (g_midi_count == CB_MIDI_RING_CAP) {
        g_midi_head = (g_midi_head + 1) % CB_MIDI_RING_CAP;
        g_midi_count--;
    }
    size_t tail = (g_midi_head + g_midi_count) % CB_MIDI_RING_CAP;
    g_midi_ring[tail].note = note;
    g_midi_ring[tail].vel = vel;
    g_midi_count++;
    pthread_mutex_unlock(&g_midi_mu);
}

static void *midi_worker_main(void *arg) {
    (void)arg;
    int fd = open("/dev/snd/seq", O_RDWR | O_NONBLOCK);
    if (fd < 0) {
        return NULL;
    }

    int self_client = -1;
    if (ioctl(fd, SNDRV_SEQ_IOCTL_CLIENT_ID, &self_client) < 0 || self_client < 0) {
        close(fd);
        return NULL;
    }

    struct snd_seq_client_info cinfo;
    memset(&cinfo, 0, sizeof(cinfo));
    cinfo.client = self_client;
    if (ioctl(fd, SNDRV_SEQ_IOCTL_GET_CLIENT_INFO, &cinfo) == 0) {
        snprintf(cinfo.name, sizeof(cinfo.name), "AkaiFireMidiTap");
        ioctl(fd, SNDRV_SEQ_IOCTL_SET_CLIENT_INFO, &cinfo);
    }

    struct snd_seq_port_info pinfo;
    memset(&pinfo, 0, sizeof(pinfo));
    pinfo.addr.client = (unsigned char)self_client;
    snprintf(pinfo.name, sizeof(pinfo.name), "MIDI In");
    pinfo.capability = SNDRV_SEQ_PORT_CAP_WRITE | SNDRV_SEQ_PORT_CAP_SUBS_WRITE;
    pinfo.type = SNDRV_SEQ_PORT_TYPE_MIDI_GENERIC | SNDRV_SEQ_PORT_TYPE_APPLICATION;
    if (ioctl(fd, SNDRV_SEQ_IOCTL_CREATE_PORT, &pinfo) < 0) {
        close(fd);
        return NULL;
    }
    int self_port = pinfo.addr.port;

    /* Subscribe to System:Announce (0:1) to pick up hot-plugged USB MIDI devices. */
    midi_subscribe(fd, 0, 1, self_client, self_port);

    /* Enumerate and passively subscribe to all current hardware MIDI inputs. */
    memset(&cinfo, 0, sizeof(cinfo));
    cinfo.client = -1;
    while (ioctl(fd, SNDRV_SEQ_IOCTL_QUERY_NEXT_CLIENT, &cinfo) == 0) {
        memset(&pinfo, 0, sizeof(pinfo));
        pinfo.addr.client = (unsigned char)cinfo.client;
        pinfo.addr.port = -1;
        while (ioctl(fd, SNDRV_SEQ_IOCTL_QUERY_NEXT_PORT, &pinfo) == 0) {
            if (should_subscribe_midi_port(self_client, &cinfo, &pinfo)) {
                midi_subscribe(fd, pinfo.addr.client, pinfo.addr.port, self_client, self_port);
            }
        }
    }

    for (;;) {
        pthread_mutex_lock(&g_mu);
        int stopping = g_stop;
        pthread_mutex_unlock(&g_mu);
        if (stopping) {
            break;
        }

        struct pollfd pfd;
        pfd.fd = fd;
        pfd.events = POLLIN;
        pfd.revents = 0;
        int rc = poll(&pfd, 1, CB_POLL_SLICE_MS);
        if (rc <= 0) {
            continue;
        }

        struct snd_seq_event ev;
        for (;;) {
            ssize_t n = read(fd, &ev, sizeof(ev));
            if (n < (ssize_t)sizeof(ev)) {
                break;
            }
            if (ev.type == SNDRV_SEQ_EVENT_PORT_START) {
                struct snd_seq_client_info nc;
                struct snd_seq_port_info np;
                memset(&nc, 0, sizeof(nc));
                memset(&np, 0, sizeof(np));
                nc.client = ev.data.addr.client;
                np.addr = ev.data.addr;
                if (ioctl(fd, SNDRV_SEQ_IOCTL_GET_CLIENT_INFO, &nc) == 0
                    && ioctl(fd, SNDRV_SEQ_IOCTL_GET_PORT_INFO, &np) == 0
                    && should_subscribe_midi_port(self_client, &nc, &np)) {
                    midi_subscribe(fd, np.addr.client, np.addr.port, self_client, self_port);
                }
            } else if (ev.type == SNDRV_SEQ_EVENT_NOTEON) {
                if (ev.data.note.velocity > 0 && ev.data.note.note <= 127) {
                    midi_push_noteon(ev.data.note.note, ev.data.note.velocity);
                }
            }
        }
    }

    close(fd);
    return NULL;
}

static void init_cv_locked(void) {
    if (!g_cv_init) {
        pthread_condattr_t attr;
        pthread_condattr_init(&attr);
        pthread_condattr_setclock(&attr, CLOCK_MONOTONIC);
        pthread_cond_init(&g_cv, &attr);
        pthread_condattr_destroy(&attr);
        g_cv_init = 1;
    }
}

static void update_first_load_locked(void) {
    long my_pid = (long)getpid();
    long saved_pid = 0;
    int fd = open(g_pid_path, O_RDONLY);
    if (fd >= 0) {
        char buf[32];
        ssize_t n = read(fd, buf, sizeof(buf) - 1);
        close(fd);
        if (n > 0) {
            buf[n] = '\0';
            saved_pid = strtol(buf, NULL, 10);
        }
    }
    if (g_start_count > 0 || (saved_pid > 0 && saved_pid == my_pid)) {
        g_is_first_load = 0;
    } else {
        g_is_first_load = 1;
        int wfd = open(g_pid_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (wfd >= 0) {
            char buf[32];
            int len = snprintf(buf, sizeof(buf), "%ld\n", my_pid);
            if (len > 0) {
                ssize_t ignored = write(wfd, buf, (size_t)len);
                (void)ignored;
            }
            close(wfd);
        }
    }
    g_start_count++;
}

CB_EXPORT int fire_cb_start(void *L) {
    (void)L;
    pthread_mutex_lock(&g_mu);
    init_paths();
    update_first_load_locked();
    if (g_running) {
        /* Hot-reload without prior stop: force re-delivery to the new Lua VM. */
        g_active = 0;
        g_last_polled_seq = 0;
        g_rx_len = 0;
        g_rx_pos = 0;
        g_tx_len = 0;
        pthread_cond_signal(&g_cv);
        pthread_mutex_unlock(&g_mu);
        return 0;
    }
    init_cv_locked();
    g_stop = 0;
    g_active = 0;
    g_snap_seq = 0;
    g_last_polled_seq = 0;
    g_snap_len = 0;
    g_snap_buf[0] = '\0';
    g_prev_key[0] = '\0';
    g_prev_body[0] = '\0';
    g_rx_len = 0;
    g_rx_pos = 0;
    g_tx_len = 0;
    if (pthread_create(&g_worker, NULL, worker_main, NULL) == 0) {
        g_running = 1;
    }
    if (!g_midi_running && pthread_create(&g_midi_worker, NULL, midi_worker_main, NULL) == 0) {
        g_midi_running = 1;
    }
    pthread_mutex_unlock(&g_mu);
    return 0;
}

CB_EXPORT int fire_cb_stop(void *L) {
    (void)L;
    pthread_t th, midi_th;
    int was_running = 0, was_midi_running = 0;
    pthread_mutex_lock(&g_mu);
    g_stop = 1;
    pthread_cond_broadcast(&g_cv);
    if (g_running) {
        th = g_worker;
        g_running = 0;
        was_running = 1;
    }
    if (g_midi_running) {
        midi_th = g_midi_worker;
        g_midi_running = 0;
        was_midi_running = 1;
    }
    pthread_mutex_unlock(&g_mu);
    if (was_running) {
        pthread_join(th, NULL);
    }
    if (was_midi_running) {
        pthread_join(midi_th, NULL);
    }
    pthread_mutex_lock(&g_mu);
    queue_clear_locked();
    g_rx_len = 0;
    g_rx_pos = 0;
    g_tx_len = 0;
    pthread_mutex_unlock(&g_mu);
    pthread_mutex_lock(&g_midi_mu);
    g_midi_head = 0;
    g_midi_count = 0;
    g_midi_rx_len = 0;
    g_midi_rx_pos = 0;
    pthread_mutex_unlock(&g_midi_mu);
    unlink(g_snap_tmp_path);
    unlink(g_snap_path);
    return 0;
}

/*
 * Zero-symbol external ALSA Sequencer MIDI input tap.
 * fire_cb_midi_rx args: ("0".."9", ",", ";") -> k in [1..12] yields arg (13 - k).
 */
CB_EXPORT int fire_cb_midi_clear(void *L) {
    (void)L;
    pthread_mutex_lock(&g_midi_mu);
    g_midi_head = 0;
    g_midi_count = 0;
    g_midi_rx_len = 0;
    g_midi_rx_pos = 0;
    pthread_mutex_unlock(&g_midi_mu);
    return 0;
}

CB_EXPORT int fire_cb_midi_begin(void *L) {
    (void)L;
    pthread_mutex_lock(&g_midi_mu);
    if (g_midi_count == 0) {
        pthread_mutex_unlock(&g_midi_mu);
        return 0;
    }
    size_t pos = 0;
    while (g_midi_count > 0) {
        cb_midi_ev_t ev = g_midi_ring[g_midi_head];
        g_midi_head = (g_midi_head + 1) % CB_MIDI_RING_CAP;
        g_midi_count--;
        int n = snprintf(g_midi_rx_buf + pos, sizeof(g_midi_rx_buf) - pos,
                         "%s%u,%u", (pos > 0) ? ";" : "", (unsigned)ev.note, (unsigned)ev.vel);
        if (n <= 0 || (size_t)n >= sizeof(g_midi_rx_buf) - pos) {
            break;
        }
        pos += (size_t)n;
    }
    g_midi_rx_len = pos;
    g_midi_rx_pos = 0;
    pthread_mutex_unlock(&g_midi_mu);
    return (pos > 0) ? 1 : 0;
}

CB_EXPORT int fire_cb_midi_rx(void *L) {
    (void)L;
    while (g_midi_rx_pos < g_midi_rx_len) {
        char c = g_midi_rx_buf[g_midi_rx_pos++];
        if (c >= '0' && c <= '9') {
            return 12 - (int)(c - '0');
        }
        if (c == ',') return 2;
        if (c == ';') return 1;
    }
    return 0;
}

/*
 * Zero-symbol first-load check for this MPC process PID.
 * Called from Lua as isFirstLoad(true): returns true (1) on Load #1,
 * nil (0) on any hot-reload within the same MPC PID (even across dlclose).
 */
CB_EXPORT int fire_cb_is_first_load(void *L) {
    (void)L;
    pthread_mutex_lock(&g_mu);
    int first = g_is_first_load ? 1 : 0;
    pthread_mutex_unlock(&g_mu);
    return first;
}

__attribute__((destructor))
static void fire_cb_on_dlclose(void) {
    fire_cb_stop(NULL);
}

/*
 * Zero-symbol C -> Lua snapshot stream.
 * Call from Lua as:
 *   if rxBegin(true) then
 *     repeat
 *       local ch = rx("0","1","2","3","4","5","6","7","8","9",",",";","-","V")
 *     until not ch
 *   end
 * Returning k in [1..14] yields argument (15 - k); returning 0 yields nil.
 */
CB_EXPORT int fire_cb_rx_begin(void *L) {
    (void)L;
    pthread_mutex_lock(&g_mu);
    if (g_snap_len > 0 && g_snap_seq != g_last_polled_seq) {
        g_last_polled_seq = g_snap_seq;
        memcpy(g_rx_buf, g_snap_buf, g_snap_len);
        g_rx_len = g_snap_len;
        g_rx_pos = 0;
        pthread_mutex_unlock(&g_mu);
        return 1;
    }
    pthread_mutex_unlock(&g_mu);
    return 0;
}

CB_EXPORT int fire_cb_rx(void *L) {
    (void)L;
    while (g_rx_pos < g_rx_len) {
        char c = g_rx_buf[g_rx_pos++];
        if (c >= '0' && c <= '9') {
            return 14 - (int)(c - '0');
        }
        if (c == ',') return 4;
        if (c == ';') return 3;
        if (c == '-') return 2;
        if (c == 'V') return 1;
    }
    return 0;
}

/* Zero-symbol Lua -> C command encoder (17 zero-arg, zero-return functions). */
static void tx_append(char ch) {
    if (g_tx_len + 1 < sizeof(g_tx_buf)) {
        g_tx_buf[g_tx_len++] = ch;
    }
}

static void tx_reset_with(const char *prefix) {
    size_t len = strlen(prefix);
    if (len < sizeof(g_tx_buf)) {
        memcpy(g_tx_buf, prefix, len);
        g_tx_len = len;
    } else {
        g_tx_len = 0;
    }
}

#define DEF_TX_DIGIT(d) \
    CB_EXPORT int fire_cb_t##d(void *L) { (void)L; tx_append((char)('0' + (d))); return 0; }

DEF_TX_DIGIT(0)
DEF_TX_DIGIT(1)
DEF_TX_DIGIT(2)
DEF_TX_DIGIT(3)
DEF_TX_DIGIT(4)
DEF_TX_DIGIT(5)
DEF_TX_DIGIT(6)
DEF_TX_DIGIT(7)
DEF_TX_DIGIT(8)
DEF_TX_DIGIT(9)

CB_EXPORT int fire_cb_tc(void *L) { (void)L; tx_append(','); return 0; }
CB_EXPORT int fire_cb_ts(void *L) { (void)L; tx_append(';'); return 0; }
CB_EXPORT int fire_cb_tm(void *L) { (void)L; tx_append('-'); return 0; }

CB_EXPORT int fire_cb_tR(void *L) { (void)L; tx_reset_with("REPLACE"); return 0; }
CB_EXPORT int fire_cb_tS(void *L) { (void)L; tx_reset_with("SYNC"); return 0; }
CB_EXPORT int fire_cb_tA(void *L) { (void)L; tx_reset_with("ACTIVE"); return 0; }

CB_EXPORT int fire_cb_tE(void *L) {
    (void)L;
    pthread_mutex_lock(&g_mu);
    if (g_running && g_tx_len > 0) {
        queue_push_locked(g_tx_buf, g_tx_len);
        pthread_cond_signal(&g_cv);
    }
    g_tx_len = 0;
    pthread_mutex_unlock(&g_mu);
    return 0;
}
