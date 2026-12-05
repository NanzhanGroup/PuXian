/* shim/signal.h —— 转发垫片
 * ------------------------------------------------------------
 * 为什么需要它：runtime 的 `#include <signal.h>` 在 -I 顺序下会先命中本
 * 目录，而 mingw 的 signal.h 提供 SIGINT/SIG_IGN 等基础常量，不能丢。
 * 用 `#include_next`（clang/gcc 扩展）继续搜索**后续**目录拿到真头。
 *
 * 注意：本文件**不引入 pxcompat.h**。原因是一个真实的包含环：
 *   runtime.h → <pthread.h> → <signal.h> → 本文件 → pxcompat.h →
 *   <pthread.h>（此时还没展开完）⇒ pthread_t 未定义。
 * pxcompat.h 由 runtime.h 在**所有标准头之后**单点引入。 */
#ifndef PX_WIN_SHIM_SIGNAL_H
#define PX_WIN_SHIM_SIGNAL_H
#include_next <signal.h>
#endif
