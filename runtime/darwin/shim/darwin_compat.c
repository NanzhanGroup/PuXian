/* runtime/darwin/shim/darwin_compat.c —— M535：macOS(Darwin) 平台垫片（epoll → kqueue）
 *
 * 为什么有它：runtime.c 的事件驱动 keep-alive 内核（M88）以 epoll 为原语，共 30 处调用点
 *   （epoll_ctl 11 / epoll_wait 12 / epoll_create1 1，另加 6 处空操作/诊断位）。
 *   与其把这 30 处改成 kqueue（并让 Linux/Windows 再分叉一遍），不如照 Windows 的办法
 *   在**平台层**把 epoll API 实现出来：调用点零改动。
 *
 * 实现要点（与 sys/epoll.h 的映射表对应）：
 *   · epfd 就是 kqueue() 返回的 fd；每实例一张登记表（fd → events + 用户 data）。
 *   · epoll_ctl(ADD/MOD)：先对 EVFILT_READ / EVFILT_WRITE 各发一次 EV_DELETE（忽略 ENOENT），
 *     再按新掩码 EV_ADD（EPOLLET ⇒ EV_CLEAR）。
 *   · epoll_wait：kevent() 等事件，把 (filter, flags, fflags) 还原成 epoll 事件位；
 *     同一 fd 的多条（读+写）合并成一条（Linux epoll 粒度）；data 取登记时用户给的那份。
 *   · 线程安全：登记表有互斥锁；kevent() 等待本身不入锁（与 epoll 同：等待可与 ctl 并发）。
 *
 * ⚠ 不做（与 Windows 垫片同款口径，写明在此不装懂）：
 *   · EPOLLONESHOT / EPOLLEXCLUSIVE 无映射（调用点未用）；
 *   · eventfd / signalfd 不存在（macOS 无）；
 *   · EPOLL_CTL_ADD 对已登记 fd 按 MOD 刷新（不返回 EEXIST）—— fd 关闭后 kqueue 会自动摘除，
 *     而本登记表不知道，按刷新处理可让 fd 复用时重新登记成功。
 */
#include <sys/types.h>
#include <sys/event.h>
#include <sys/time.h>
#include <unistd.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <fcntl.h>

#include "sys/epoll.h"

#define PX_DKQ_MAX_INST   16     /* 同时存活的 epoll 实例上限（runtime 只用 1 个） */
#define PX_DKQ_WAIT_MAX   256    /* epoll_wait 单次返回上限（调用点传 256） */

typedef struct {
    int          fd;
    unsigned int events;         /* 用户登记的 epoll 掩码 */
    epoll_data_t data;
} PxDkqEnt;

typedef struct {
    int       kq;                /* kqueue fd == epfd */
    PxDkqEnt *ents;
    int       n;
    int       cap;
} PxDkqInst;

static pthread_mutex_t g_dkq_mu = PTHREAD_MUTEX_INITIALIZER;
static PxDkqInst *g_dkq_inst[PX_DKQ_MAX_INST];

static PxDkqInst *dkq_find(int epfd) {
    int i;
    for (i = 0; i < PX_DKQ_MAX_INST; i++) {
        if (g_dkq_inst[i] && g_dkq_inst[i]->kq == epfd) return g_dkq_inst[i];
    }
    return NULL;
}

static PxDkqEnt *dkq_ent(PxDkqInst *in, int fd) {
    int i;
    for (i = 0; i < in->n; i++) {
        if (in->ents[i].fd == fd) return &in->ents[i];
    }
    return NULL;
}

/* 把 fd 的 kqueue 登记改成 events 描述的掩码（events==0 ⇒ 只摘不挂）。
 * 调用方须持 g_dkq_mu。返回 0 / -1（errno 保留）。 */
static int dkq_apply(int kq, int fd, unsigned int events) {
    struct kevent ch[2];
    int n = 0;
    int want_r = (events & (unsigned int)(EPOLLIN | EPOLLRDHUP)) != 0;
    int want_w = (events & (unsigned int)EPOLLOUT) != 0;
    unsigned short fl = EV_ADD;
    if (events & EPOLLET) fl |= EV_CLEAR;

    /* ① 先全摘（MOD 统一口径：按新掩码重建；未登记时 EV_DELETE 报 ENOENT，忽略） */
    EV_SET(&ch[0], (uintptr_t)fd, EVFILT_READ,  EV_DELETE, 0, 0, NULL);
    EV_SET(&ch[1], (uintptr_t)fd, EVFILT_WRITE, EV_DELETE, 0, 0, NULL);
    (void)kevent(kq, ch, 2, NULL, 0, NULL);

    /* ② 再按新掩码挂（⚠ EV_SET 是宏、kevp 会被求值多次 ⇒ 不要写 &ch[n++]） */
    if (want_r) { EV_SET(&ch[n], (uintptr_t)fd, EVFILT_READ,  fl, 0, 0, NULL); n++; }
    if (want_w) { EV_SET(&ch[n], (uintptr_t)fd, EVFILT_WRITE, fl, 0, 0, NULL); n++; }
    if (n == 0) return 0;
    if (kevent(kq, ch, n, NULL, 0, NULL) < 0) return -1;
    return 0;
}

int epoll_create1(int flags) {
    int kq, i;
    PxDkqInst *in;

    kq = kqueue();
    if (kq < 0) return -1;
    if (flags & EPOLL_CLOEXEC) (void)fcntl(kq, F_SETFD, FD_CLOEXEC);

    in = (PxDkqInst *)calloc(1, sizeof(*in));
    if (!in) { close(kq); errno = ENOMEM; return -1; }
    in->kq = kq;

    pthread_mutex_lock(&g_dkq_mu);
    for (i = 0; i < PX_DKQ_MAX_INST; i++) {
        if (!g_dkq_inst[i]) { g_dkq_inst[i] = in; in = NULL; break; }
    }
    pthread_mutex_unlock(&g_dkq_mu);
    if (in) { free(in); close(kq); errno = EMFILE; return -1; }
    return kq;
}

int epoll_ctl(int epfd, int op, int fd, struct epoll_event *ev) {
    PxDkqInst *in;
    PxDkqEnt *e;
    int rc = 0;

    if (fd < 0) { errno = EBADF; return -1; }
    if (op != EPOLL_CTL_ADD && op != EPOLL_CTL_MOD && op != EPOLL_CTL_DEL) {
        errno = EINVAL; return -1;
    }
    if (op != EPOLL_CTL_DEL && !ev) { errno = EFAULT; return -1; }

    pthread_mutex_lock(&g_dkq_mu);
    in = dkq_find(epfd);
    if (!in) { pthread_mutex_unlock(&g_dkq_mu); errno = EBADF; return -1; }
    e = dkq_ent(in, fd);

    if (op == EPOLL_CTL_DEL) {
        if (!e) { pthread_mutex_unlock(&g_dkq_mu); errno = ENOENT; return -1; }
        (void)dkq_apply(in->kq, fd, 0);
        *e = in->ents[in->n - 1];      /* 交换删除 */
        in->n--;
        pthread_mutex_unlock(&g_dkq_mu);
        return 0;
    }

    if (op == EPOLL_CTL_ADD) {
        if (e) {                       /* 已登记 ⇒ 按刷新处理（见文件头「偏差」） */
            if (dkq_apply(in->kq, fd, ev->events) < 0) { rc = -1; goto out; }
            e->events = ev->events; e->data = ev->data;
            goto out;
        }
        if (in->n == in->cap) {
            int nc = in->cap ? in->cap * 2 : 64;
            PxDkqEnt *ne = (PxDkqEnt *)realloc(in->ents, (size_t)nc * sizeof(*ne));
            if (!ne) { errno = ENOMEM; rc = -1; goto out; }
            in->ents = ne; in->cap = nc;
        }
        if (dkq_apply(in->kq, fd, ev->events) < 0) { rc = -1; goto out; }
        in->ents[in->n].fd = fd;
        in->ents[in->n].events = ev->events;
        in->ents[in->n].data = ev->data;
        in->n++;
        goto out;
    }

    /* EPOLL_CTL_MOD */
    if (!e) { errno = ENOENT; rc = -1; goto out; }
    if (dkq_apply(in->kq, fd, ev->events) < 0) { rc = -1; goto out; }
    e->events = ev->events; e->data = ev->data;

out:
    pthread_mutex_unlock(&g_dkq_mu);
    return rc;
}

static unsigned int dkq_mask_of(const struct kevent *kev) {
    unsigned int m = 0;
    if (kev->filter == EVFILT_READ) {
        m |= EPOLLIN;
        if (kev->flags & EV_EOF) {
            m |= EPOLLRDHUP;                 /* 对端 FIN：Linux epoll 的 EPOLLRDHUP 语义 */
            if (kev->fflags != 0) m |= EPOLLERR;
        }
    } else if (kev->filter == EVFILT_WRITE) {
        m |= EPOLLOUT;
        if (kev->flags & EV_EOF) {
            m |= EPOLLHUP;
            if (kev->fflags != 0) m |= EPOLLERR;
        }
    } else {
        m |= EPOLLERR;
    }
    if (kev->flags & EV_ERROR) m |= EPOLLERR;
    return m;
}

int epoll_wait(int epfd, struct epoll_event *evs, int maxev, int timeout_ms) {
    PxDkqInst *in;
    struct kevent kev[PX_DKQ_WAIT_MAX];
    int outfds[PX_DKQ_WAIT_MAX];
    struct timespec ts, *tsp = NULL;
    int kq, r, i, n = 0;

    if (!evs || maxev <= 0) { errno = EINVAL; return -1; }
    if (maxev > PX_DKQ_WAIT_MAX) maxev = PX_DKQ_WAIT_MAX;

    pthread_mutex_lock(&g_dkq_mu);
    in = dkq_find(epfd);
    kq = in ? in->kq : -1;
    pthread_mutex_unlock(&g_dkq_mu);
    if (kq < 0) { errno = EBADF; return -1; }

    if (timeout_ms >= 0) {
        ts.tv_sec  = timeout_ms / 1000;
        ts.tv_nsec = (long)(timeout_ms % 1000) * 1000000L;
        tsp = &ts;
    }
    r = kevent(kq, NULL, 0, kev, maxev, tsp);
    if (r < 0) return -1;                 /* EINTR 等原样上抛（调用方自己重试） */
    if (r == 0) return 0;

    pthread_mutex_lock(&g_dkq_mu);
    in = dkq_find(epfd);
    for (i = 0; i < r; i++) {
        int fd = (int)kev[i].ident;
        unsigned int m = dkq_mask_of(&kev[i]);
        PxDkqEnt *e = in ? dkq_ent(in, fd) : NULL;
        int j, merged = 0;
        for (j = 0; j < n; j++) {          /* 同 fd 合并（读+写 → 一条） */
            if (outfds[j] == fd) { evs[j].events |= m; merged = 1; break; }
        }
        if (merged) continue;
        if (n >= maxev) break;
        outfds[n] = fd;
        evs[n].events = m;
        if (e) evs[n].data = e->data;
        else { memset(&evs[n].data, 0, sizeof(evs[n].data)); evs[n].data.fd = fd; }
        n++;
    }
    pthread_mutex_unlock(&g_dkq_mu);
    return n;
}
