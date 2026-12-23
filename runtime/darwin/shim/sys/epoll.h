/* runtime/darwin/shim/sys/epoll.h —— M535：macOS(Darwin) 的 epoll 垫片
 *
 * macOS 没有 epoll(7)（只有 kqueue(2)）。本垫片把 epoll API 用 kqueue 实现，
 * 使 runtime.c 里 30 处 epoll 调用点**零改动**可用（-I runtime/darwin/shim 排在
 * 系统头之前；结构与 Windows 的 runtime/win32/shim/sys/epoll.h 同款）。
 *
 * 语义映射（实现在 darwin_compat.c）：
 *   epoll_create1(flags)            → kqueue()（返回的 kq fd 即 epfd）
 *   EPOLL_CTL_ADD / MOD / DEL       → kevent(EV_ADD / EV_DELETE) 增删 EVFILT_READ/WRITE
 *   EPOLLIN | EPOLLRDHUP            → EVFILT_READ
 *   EPOLLOUT                        → EVFILT_WRITE
 *   EPOLLET                         → EV_CLEAR（kqueue 的边缘触发等价物）
 *   EV_EOF（读滤器）                → EPOLLRDHUP（对端 FIN）；fflags≠0 再置 EPOLLERR
 *   EV_EOF（写滤器）                → EPOLLHUP（fflags≠0 再置 EPOLLERR）
 *   EV_ERROR                        → EPOLLERR
 *
 * 已知偏差（如实写在这里，不许含糊）：
 *   · EPOLL_CTL_ADD 对**已登记** fd 不返回 EEXIST，而是按 MOD 语义刷新（fd 复用安全：
 *     kqueue 在该 fd close 时已自动摘除，登记表可能陈旧）；
 *   · 不支持 EPOLLONESHOT / EPOLLEXCLUSIVE；事件掩码只保留上表这些位；
 *   · 同一个 fd 的读写事件由 epoll_wait 合并成一条（同 Linux epoll 的粒度）。
 */
#ifndef PX_DARWIN_SHIM_SYS_EPOLL_H
#define PX_DARWIN_SHIM_SYS_EPOLL_H

#include <stdint.h>

#ifndef EPOLLIN
#define EPOLLIN     0x001
#define EPOLLOUT    0x004
#define EPOLLERR    0x008
#define EPOLLHUP    0x010
#define EPOLLRDHUP  0x2000
#define EPOLLET     0x80000000u
#define EPOLL_CTL_ADD 1
#define EPOLL_CTL_DEL 2
#define EPOLL_CTL_MOD 3
#define EPOLL_CLOEXEC 0x80000
#endif

#ifndef PX_EPOLL_TYPES_DEFINED
#define PX_EPOLL_TYPES_DEFINED
typedef union epoll_data {
    void *ptr;
    int fd;
    unsigned int u32;
    unsigned long long u64;
} epoll_data_t;
struct epoll_event { unsigned int events; epoll_data_t data; };
#endif

int epoll_create1(int flags);
int epoll_ctl(int epfd, int op, int fd, struct epoll_event *ev);
int epoll_wait(int epfd, struct epoll_event *evs, int maxev, int timeout_ms);

#endif /* PX_DARWIN_SHIM_SYS_EPOLL_H */
