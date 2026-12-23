/* tests/darwin/mock_include/sys/event.h —— M535：kqueue(2) 的**最小 mock 头**（Linux 宿主跑门用）
 *
 * 为什么需要：kqueue 是 BSD/macOS 独有，Linux 上没有 <sys/event.h>。为了让
 *   runtime/darwin/shim/darwin_compat.c（epoll→kqueue 后端）能在 Linux 上被编译并跑单测，
 *   这里按 FreeBSD/macOS 的公开 ABI 定义最小类型与常量；实现见 tests/darwin/kq_mock.c
 *   （用 poll(2) 模拟就绪判定，语义按 man kqueue 的公开文档）。
 *
 * ⚠ 这只服务「门」（selfhost/check_m535_kqueue.sh），不参与任何产品构建：
 *   macOS 真构建用系统 <sys/event.h>（-I 不含本目录）。
 */
#ifndef PX_TEST_MOCK_SYS_EVENT_H
#define PX_TEST_MOCK_SYS_EVENT_H

#include <stdint.h>
#include <stddef.h>
#include <time.h>

struct kevent {
    uintptr_t ident;
    short     filter;
    unsigned short flags;
    unsigned int fflags;
    intptr_t  data;
    void     *udata;
};

#define EVFILT_READ   (-1)
#define EVFILT_WRITE  (-2)

#define EV_ADD        0x0001
#define EV_DELETE     0x0002
#define EV_ENABLE     0x0004
#define EV_DISABLE    0x0008
#define EV_ONESHOT    0x0010
#define EV_CLEAR      0x0020
#define EV_RECEIPT    0x0040
#define EV_DISPATCH   0x0080
#define EV_EOF        0x8000
#define EV_ERROR      0x4000

#define EV_SET(kevp, a, b, c, d, e, f) do { \
    (kevp)->ident = (uintptr_t)(a); \
    (kevp)->filter = (short)(b); \
    (kevp)->flags = (unsigned short)(c); \
    (kevp)->fflags = (unsigned int)(d); \
    (kevp)->data = (intptr_t)(e); \
    (kevp)->udata = (void *)(f); \
} while (0)

int kqueue(void);
int kevent(int kq, const struct kevent *changelist, int nchanges,
           struct kevent *eventlist, int nevents, const struct timespec *timeout);

/* mock 专用查询（门内自证用）：取某 fd 在某滤器上的注册 flags；0 = 未注册 */
unsigned short px_mock_kq_flags(int kq, int fd, int filter);

#endif
