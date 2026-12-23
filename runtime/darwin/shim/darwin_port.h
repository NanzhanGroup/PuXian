/* runtime/darwin/shim/darwin_port.h —— M535：macOS(Darwin) 的编译期兼容垫片
 * 由 runtime.h 在 #ifdef __APPLE__ 下包含（与 Windows 的 pxcompat.h 同款位置）。
 *
 * 内容只做「名字/常量对齐」，不改语义：
 *   · struct stat 的 st_mtim（Linux）→ st_mtimespec（BSD，同布局）
 *   · CLOCK_MONOTONIC_COARSE 不存在 → 退 CLOCK_MONOTONIC
 *   · MSG_NOSIGNAL 不存在 → 0（runtime 初始化时已 signal(SIGPIPE, SIG_IGN)）
 *   · pthread_getattr_np 不存在 → 见 runtime.c 的 px_thread_stack_bounds()
 *     （用 pthread_get_stackaddr_np / pthread_get_stacksize_np）
 */
#ifndef PX_DARWIN_PORT_H
#define PX_DARWIN_PORT_H

/* Darwin 的 ucontext.h 要求 _XOPEN_SOURCE 才暴露 setcontext/getcontext（GC 暂停路径用） */
#ifndef _XOPEN_SOURCE
#define _XOPEN_SOURCE 600
#endif

#include <sys/stat.h>
#include <time.h>
#include <sys/socket.h>

#ifndef st_mtim
#define st_mtim st_mtimespec
#endif

#ifndef CLOCK_MONOTONIC_COARSE
#define CLOCK_MONOTONIC_COARSE CLOCK_MONOTONIC
#endif

#ifndef MSG_NOSIGNAL
#define MSG_NOSIGNAL 0
#endif

/* POLLRDHUP 不存在（半关检测退化：仅 POLLHUP/POLLERR；见 PORTING_MACOS.md） */
#ifndef POLLRDHUP
#define POLLRDHUP 0
#endif

#endif /* PX_DARWIN_PORT_H */
