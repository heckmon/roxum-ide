#define _GNU_SOURCE
#include <stdio.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/ioctl.h>
#include <sys/reboot.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

#define MAGIC 0xA5
#define MAX_SESS 256
#define STDIN_TAG 0xFFFFFFFFu

enum {
    T_OPEN = 'O',
    T_DATA = 'D',
    T_RESIZE = 'R',
    T_CLOSE = 'X',
    T_POWEROFF = 'P',
    T_SPAWN = 'S',
    T_STDIO = 'I',
    T_STDIO_EOF = 'E',
    T_SPAWN_EXIT = 'Q',
};

#define MAX_LSP 64
static int lsp_stdin[MAX_LSP], lsp_stdout[MAX_LSP], sigchld_pipe[2];;
static pid_t lsp_pid[MAX_LSP];
static int master[MAX_SESS];
static pid_t child[MAX_SESS];
static int ep;
static unsigned char inbuf[1 << 17];
static size_t inlen;

static int write_all(int fd, const void *p, size_t n) {
    const unsigned char *c = p;
    while (n) {
        ssize_t w = write(fd, c, n);
        if (w < 0) { if (errno == EINTR) continue; return -1; }
        c += w; n -= w;
    }
    return 0;
}

static void send_frame(unsigned char type, unsigned sid, const void *data, uint16_t len) {
    unsigned char h[5] = { MAGIC, type, (unsigned char)sid, len >> 8, len & 0xff };
    if (write_all(1, h, 5) < 0) _exit(0);          /* host gone */
    if (len && write_all(1, data, len) < 0) _exit(0);
}

static void close_session(unsigned sid, int notify) {
    if (master[sid] < 0) return;
    epoll_ctl(ep, EPOLL_CTL_DEL, master[sid], NULL);
    close(master[sid]);
    master[sid] = -1;

    int status = 0;
    waitpid(child[sid], &status, 0);
    int code = WIFEXITED(status) ? WEXITSTATUS(status)
    : WIFSIGNALED(status) ? -WTERMSIG(status)
    : -1;

    if (notify) {
        unsigned char buf[4] = {
            (unsigned char)(code >> 24),
            (unsigned char)(code >> 16),
            (unsigned char)(code >> 8),
            (unsigned char)(code),
        };
        send_frame(T_CLOSE, sid, buf, 4);
    }
}

static void sigchld_handler(int sig) {
    (void)sig;
    unsigned char b = 1;
    ssize_t _ = write(sigchld_pipe[1], &b, 1);
    (void)_;
}

static void open_session(unsigned sid, uint16_t cols, uint16_t rows, const unsigned char *extra, uint16_t extra_len) {
    if (master[sid] >= 0) return;
    int m = posix_openpt(O_RDWR | O_NOCTTY | O_CLOEXEC);
    if (m < 0 || grantpt(m) < 0 || unlockpt(m) < 0) {
        if (m >= 0) close(m);
        send_frame(T_CLOSE, sid, NULL, 0);
        return;
    }
    struct winsize ws = { .ws_row = rows, .ws_col = cols };
    ioctl(m, TIOCSWINSZ, &ws);
    char *name = ptsname(m);
    const char *cmd = NULL;

    pid_t pid = fork();
    if (pid < 0) { close(m); send_frame(T_CLOSE, sid, NULL, 0); return; }
    if (pid == 0) {
        setsid();
        int s = open(name, O_RDWR);
        close(m);
        if (s < 0) _exit(1);
        ioctl(s, TIOCSCTTY, 0);
        dup2(s, 0); dup2(s, 1); dup2(s, 2);
        if (s > 2) close(s);

        clearenv();
        setenv("TERM", "xterm-256color", 1);
        setenv("HOME", "/", 1);
        setenv("PATH", "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin", 1);

        if (extra && extra_len > 0) {
            const char *p   = (const char *)extra;
            const char *end = p + extra_len;

            size_t cwd_len = strnlen(p, (size_t)(end - p));
            if (cwd_len > 0) {
                char *dir = malloc(cwd_len + 1);
                if (dir) {
                    memcpy(dir, p, cwd_len);
                    dir[cwd_len] = 0;
                    chdir(dir);
                    free(dir);
                }
            }
            p += cwd_len + 1;
            if (p >= end) goto spawn;

            while (p < end) {
                size_t kv_len = strnlen(p, (size_t)(end - p));
                if (kv_len == 0) {
                    p += 1;
                    break;
                }
                const char *eq = memchr(p, '=', kv_len);
                if (eq) {
                    size_t klen = (size_t)(eq - p);
                    char *key = malloc(klen + 1);
                    if (key) {
                        memcpy(key, p, klen);
                        key[klen] = 0;
                        setenv(key, eq + 1, 1);
                        free(key);
                    }
                }
                p += kv_len + 1;
            }

            if (p < end) {
                size_t cmd_len = strnlen(p, (size_t)(end - p));
                if (cmd_len > 0) {
                    char *c = malloc(cmd_len + 1);
                    if (c) {
                        memcpy(c, p, cmd_len);
                        c[cmd_len] = 0;
                        cmd = c;
                    }
                }
            }
        }

        spawn:
        if (cmd) {
            execl("/bin/sh", "sh", "-c", cmd, (char *)NULL);
        } else {
            execl("/bin/sh", "sh", "-l", (char *)NULL);
        }
        _exit(127);
    }

    master[sid] = m;
    child[sid] = pid;
    struct epoll_event e = { .events = EPOLLIN, .data.u32 = sid };
    epoll_ctl(ep, EPOLL_CTL_ADD, m, &e);
}

static void pump_master(unsigned sid) {
    unsigned char buf[4096];
    ssize_t n = read(master[sid], buf, sizeof buf);
    if (n > 0) send_frame(T_DATA, sid, buf, (uint16_t)n);
    else if (n < 0 && errno == EINTR) return;
    else close_session(sid, 1);
}

static void reap_children(void) {
    for (int ch = 0; ch < MAX_LSP; ch++) {
        if (lsp_pid[ch] <= 0) continue;

        int status = 0;
        pid_t pid = waitpid(lsp_pid[ch], &status, WNOHANG);
        if (pid <= 0) continue;

        int code = WIFEXITED(status) ? WEXITSTATUS(status)
        : WIFSIGNALED(status) ? -WTERMSIG(status)
        : -1;

        if (lsp_stdin[ch] >= 0) { close(lsp_stdin[ch]); lsp_stdin[ch] = -1; }
        lsp_pid[ch] = -1;

        unsigned char payload[5] = {
            (unsigned char)ch,
            (unsigned char)(code >> 24),
            (unsigned char)(code >> 16),
            (unsigned char)(code >> 8),
            (unsigned char)code,
        };
        send_frame(T_SPAWN_EXIT, 0, payload, 5);
    }
}

static void pump_lsp(unsigned ch) {
    unsigned char buf[4096];
    ssize_t n = read(lsp_stdout[ch], buf, sizeof buf);
    if (n > 0) {
        unsigned char payload[1 + 4096];
        payload[0] = (unsigned char)ch;
        memcpy(payload + 1, buf, (size_t)n);
        send_frame(T_STDIO, 0, payload, (uint16_t)(1 + n));
    } else if (n < 0 && errno == EINTR) {
        return;
    } else {
        unsigned char eof[1] = { (unsigned char)ch };
        send_frame(T_STDIO_EOF, 0, eof, 1);
        epoll_ctl(ep, EPOLL_CTL_DEL, lsp_stdout[ch], NULL);
        close(lsp_stdout[ch]);
        lsp_stdout[ch] = -1;
        close(lsp_stdin[ch]);
        lsp_stdin[ch] = -1;

        reap_children();
    }
}

static void handle_frame(unsigned char type, unsigned char sid, const unsigned char *p, uint16_t len) {
    switch (type) {
    case T_OPEN:
        if (len >= 4) open_session(sid, (p[0] << 8) | p[1], (p[2] << 8) | p[3], p + 4, len - 4);
        break;
    case T_DATA:
        if (master[sid] >= 0) (void)write_all(master[sid], p, len);
        break;
    case T_RESIZE:
        if (len >= 4 && master[sid] >= 0) {
            struct winsize ws = { .ws_col = (p[0] << 8) | p[1], .ws_row = (p[2] << 8) | p[3] };
            ioctl(master[sid], TIOCSWINSZ, &ws);
        }
        break;
    case T_CLOSE:
        close_session(sid, 0);
        break;
    case T_POWEROFF:
        for (unsigned i = 0; i < MAX_SESS; i++) close_session(i, 0);
        sync();
        reboot(RB_POWER_OFF);
        break;
    case T_SPAWN: {
        if (len < 1) break;
        unsigned ch = p[0];
        if (ch >= MAX_LSP) break;

        const char *q   = (const char *)(p + 1);
        const char *end = (const char *)p + len;

        char *cwd = NULL;
        {
            size_t n = strnlen(q, (size_t)(end - q));
            if (n > 0) { cwd = malloc(n + 1); memcpy(cwd, q, n); cwd[n] = 0; }
            q += n + 1;
        }

        char *envp[128]; int envc = 0;
        while (q < end && envc < 127) {
            size_t n = strnlen(q, (size_t)(end - q));
            if (n == 0) { q += 1; break; }
            char *kv = malloc(n + 1); memcpy(kv, q, n); kv[n] = 0;
            envp[envc++] = kv;
            q += n + 1;
        }
        envp[envc] = NULL;

        char *argv[128]; int argvc = 0;
        while (q < end && argvc < 127) {
            size_t n = strnlen(q, (size_t)(end - q));
            if (n == 0) break;
            char *a = malloc(n + 1); memcpy(a, q, n); a[n] = 0;
            argv[argvc++] = a;
            q += n + 1;
        }
        argv[argvc] = NULL;
        if (argvc == 0) break;

        int in_pipe[2], out_pipe[2];
        if (pipe(in_pipe) < 0 || pipe(out_pipe) < 0) break;

        pid_t pid = fork();
        if (pid == 0) {
            setsid();
            if (cwd) chdir(cwd);
            for (int i = 0; i < envc; i++) {
                char *eq = strchr(envp[i], '=');
                if (eq) { *eq = 0; setenv(envp[i], eq + 1, 1); *eq = '='; }
            }
            dup2(in_pipe[0], 0);
            dup2(out_pipe[1], 1);
            int errlog = open("/tmp/lsp_stderr.log", O_WRONLY | O_CREAT | O_APPEND, 0644);
            if (errlog >= 0) { dup2(errlog, 2); if (errlog > 2) close(errlog); }
            close(in_pipe[1]); close(out_pipe[0]);
            execvp(argv[0], argv);
            _exit(127);
        }

        close(in_pipe[0]);
        close(out_pipe[1]);

        lsp_stdin[ch]  = in_pipe[1];
        lsp_stdout[ch] = out_pipe[0];
        lsp_pid[ch]    = pid;

        struct epoll_event ev = {
            .events = EPOLLIN,
            .data.u32 = 0x80000000u | ch,
        };
        epoll_ctl(ep, EPOLL_CTL_ADD, out_pipe[0], &ev);
        break;
    }
    case T_STDIO: {
        if (len < 1) break;
        unsigned ch = p[0];
        if (ch >= MAX_LSP) break;
        if (len == 1) {
            if (lsp_stdin[ch] >= 0) { close(lsp_stdin[ch]); lsp_stdin[ch] = -1; }
        } else if (lsp_stdin[ch] >= 0) {
            (void)write_all(lsp_stdin[ch], p + 1, len - 1);
        }
        break;
    }}
}

static void read_stdin(void) {
    ssize_t n = read(0, inbuf + inlen, sizeof inbuf - inlen);
    if (n < 0 && errno == EINTR) return;
    if (n <= 0) _exit(0);
    inlen += n;

    size_t off = 0;
    while (inlen - off >= 5) {
        unsigned char *f = inbuf + off;
        if (f[0] != MAGIC) { off++; continue; }
        uint16_t len = (f[3] << 8) | f[4];
        if (inlen - off < 5u + len) break;
        handle_frame(f[1], f[2], f + 5, len);
        off += 5 + len;
    }
    memmove(inbuf, inbuf + off, inlen - off);
    inlen -= off;
}

int main(void) {
    signal(SIGPIPE, SIG_IGN);
    for (int i = 0; i < MAX_SESS; i++) master[i] = -1;
    for (int i = 0; i < MAX_LSP; i++) {
        lsp_stdin[i] = lsp_stdout[i] = -1;
        lsp_pid[i] = -1;
    }
    struct termios t;
    if (tcgetattr(0, &t) != 0) {
        dprintf(2, "agent: tcgetattr failed errno=%d\n", errno);
    } else {
        cfmakeraw(&t);
        tcsetattr(0, TCSANOW, &t);
    }
    ep = epoll_create1(0);
    struct epoll_event e = { .events = EPOLLIN, .data.u32 = STDIN_TAG };
    epoll_ctl(ep, EPOLL_CTL_ADD, 0, &e);
    tcflush(0, TCIFLUSH);
    send_frame('H', 0, NULL, 0);

    for (;;) {
        struct epoll_event evs[16];
        int n = epoll_wait(ep, evs, 16, 500);
        if (n < 0) continue;

        reap_children();

        for (int i = 0; i < n; i++) {
            uint32_t tag = evs[i].data.u32;
            if (tag == STDIN_TAG) read_stdin();
            else if (tag & 0x80000000u) pump_lsp(tag & 0x7fffffffu);
            else pump_master(tag);
        }
    }
}
