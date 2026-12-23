/* tests/darwin/kq_mock.c —— M535：kqueue(2) 的 mock 实现（poll(2) 驱动），仅供门使用
 *
 * 模拟口径（man kqueue 公开文档）：
 *   · kqueue() 返回一个「kqueue 描述符」（本 mock 用 /dev/null 的 fd 占位）
 *   · kevent(changelist)：EV_ADD 挂/改（fd 必须有效，否则 EBADF）；EV_DELETE 摘（没挂过 ⇒ ENOENT）
 *   · kevent(eventlist)：poll() 判就绪 → EVFILT_READ 对应 POLLIN、EVFILT_WRITE 对应 POLLOUT；
 *     POLLHUP/POLLERR ⇒ 置 EV_EOF（fflags 填错误码）；EV_ONESHOT 交付后自动摘除。
 *   · ⚠ 不模拟「EV_CLEAR 的边沿抑制」（边沿只在真内核上才有）——门的 ET 断言走
 *     px_mock_kq_flags() 直接看「EV_CLEAR 有没有传下去」。
 */
#include <sys/types.h>
#include <sys/event.h>
#include <sys/time.h>
#include <poll.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>

#define MOCK_MAX_KQ     16
#define MOCK_MAX_KNOTE  256

typedef struct {
    int            fd;
    short          filter;
    unsigned short flags;
    unsigned int   fflags;
    intptr_t       data;
} Knote;

typedef struct {
    int   fd;
    int   n;
    Knote kn[MOCK_MAX_KNOTE];
} MockKq;

static MockKq g_kq[MOCK_MAX_KQ];

static MockKq *kq_find(int kq) {
    int i;
    for (i = 0; i < MOCK_MAX_KQ; i++) if (g_kq[i].fd > 0 && g_kq[i].fd == kq) return &g_kq[i];
    return NULL;
}

static int kq_index(int kq, int fd, short filter) {
    int i;
    MockKq *m = kq_find(kq);
    if (!m) return -1;
    for (i = 0; i < m->n; i++) if (m->kn[i].fd == fd && m->kn[i].filter == filter) return i;
    return -1;
}

int kqueue(void) {
    int i, fd;
    fd = open("/dev/null", O_RDONLY);
    if (fd < 0) return -1;
    for (i = 0; i < MOCK_MAX_KQ; i++) {
        if (g_kq[i].fd <= 0) { memset(&g_kq[i], 0, sizeof(g_kq[i])); g_kq[i].fd = fd; return fd; }
    }
    close(fd);
    errno = ENOMEM;
    return -1;
}

unsigned short px_mock_kq_flags(int kq, int fd, int filter) {
    int i = kq_index(kq, fd, (short)filter);
    if (i < 0) return 0;
    return kq_find(kq)->kn[i].flags;
}

int kevent(int kq, const struct kevent *changelist, int nchanges,
           struct kevent *eventlist, int nevents, const struct timespec *timeout) {
    MockKq *m = kq_find(kq);
    int i, out = 0;
    if (!m) { errno = EBADF; return -1; }

    /* ---- 变更表 ---- */
    for (i = 0; i < nchanges; i++) {
        const struct kevent *c = &changelist[i];
        int idx;
        if (c->filter != EVFILT_READ && c->filter != EVFILT_WRITE) { errno = EINVAL; return -1; }
        idx = kq_index(kq, (int)c->ident, c->filter);
        if (c->flags & EV_DELETE) {
            if (idx < 0) { errno = ENOENT; return -1; }
            m->kn[idx] = m->kn[m->n - 1];
            m->n--;
            continue;
        }
        if (c->flags & EV_ADD) {
            if (fcntl((int)c->ident, F_GETFD) < 0) { errno = EBADF; return -1; }
            if (idx < 0) {
                if (m->n >= MOCK_MAX_KNOTE) { errno = ENOMEM; return -1; }
                idx = m->n++;
                memset(&m->kn[idx], 0, sizeof(m->kn[idx]));
                m->kn[idx].fd = (int)c->ident;
                m->kn[idx].filter = c->filter;
            }
            m->kn[idx].flags = c->flags;
            m->kn[idx].fflags = c->fflags;
            m->kn[idx].data = c->data;
            continue;
        }
        if (idx < 0) { errno = ENOENT; return -1; }
        m->kn[idx].flags = c->flags;
        m->kn[idx].fflags = c->fflags;
    }

    if (nevents <= 0) return 0;

    /* ---- 就绪判定（poll）---- */
    {
        struct pollfd pf[MOCK_MAX_KNOTE];
        int map[MOCK_MAX_KNOTE];
        int n = 0, ms = -1, r;
        if (n < m->n) n = m->n;
        for (i = 0; i < m->n; i++) {
            pf[i].fd = m->kn[i].fd;
            pf[i].events = (m->kn[i].filter == EVFILT_READ) ? POLLIN : POLLOUT;
            pf[i].revents = 0;
            map[i] = i;
        }
        if (timeout) ms = (int)(timeout->tv_sec * 1000 + timeout->tv_nsec / 1000000);
        r = poll(pf, (nfds_t)m->n, ms);
        if (r < 0) return -1;
        if (r == 0) return 0;
        for (i = 0; i < m->n && out < nevents; i++) {
            short rev = pf[i].revents;
            int ev = 0;
            unsigned int fflags = 0;
            if (m->kn[i].filter == EVFILT_READ) {
                if (rev & POLLIN) ev = 1;
                if (rev & POLLHUP) { ev = 1; fflags = 0; }
                if (rev & POLLERR) { ev = 1; fflags = ECONNRESET; }
            } else {
                if (rev & POLLOUT) ev = 1;
                if (rev & POLLHUP) { ev = 1; fflags = 0; }
                if (rev & POLLERR) { ev = 1; fflags = EPIPE; }
            }
            if (!ev) continue;
            eventlist[out].ident = (uintptr_t)m->kn[i].fd;
            eventlist[out].filter = m->kn[i].filter;
            eventlist[out].flags = (unsigned short)((fflags ? EV_EOF : 0) |
                                                     ((rev & (POLLHUP | POLLERR)) ? EV_EOF : 0));
            eventlist[out].fflags = fflags;
            eventlist[out].data = m->kn[i].data;
            eventlist[out].udata = NULL;
            out++;
            if (m->kn[i].flags & EV_ONESHOT) {
                m->kn[i] = m->kn[m->n - 1];
                m->n--;
                i--;
                continue;
            }
        }
        (void)map;
    }
    return out;
}
