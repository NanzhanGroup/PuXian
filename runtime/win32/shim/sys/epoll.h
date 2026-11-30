/* shim/sys/epoll.h —— 显式桩：无等价物，P2 换 IOCP
 * epoll_create1/epoll_ctl/epoll_wait 全返回 -1（errno=ENOSYS）并各打一条
 * 一次性警告，**禁止静默降级**（文档 §5 第 9 条）。 */
#ifndef PX_WIN_SHIM_SYS_EPOLL_H
#define PX_WIN_SHIM_SYS_EPOLL_H
#include "pxcompat.h"
typedef union epoll_data { void *ptr; int fd; unsigned int u32; unsigned long long u64; } epoll_data_t;
struct epoll_event { unsigned int events; epoll_data_t data; };
int epoll_create1(int flags);
int epoll_ctl(int epfd, int op, int fd, struct epoll_event *ev);
int epoll_wait(int epfd, struct epoll_event *evs, int maxev, int timeout_ms);
#endif
