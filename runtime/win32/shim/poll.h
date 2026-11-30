/* shim/poll.h —— 类型来自 winsock2.h（struct pollfd 已由其定义，fd 为 SOCKET）
 * ------------------------------------------------------------
 * 不要在这里重定义 struct pollfd：winsock2.h:1192 已 `typedef struct pollfd`，
 * 再来一次就是 redefinition。SOCKET 在 64 位下仍为 32 位有效值，与 int 互通。
 * 实现见 win32_compat.c 的 poll()。 */
#ifndef PX_WIN_SHIM_POLL_H
#define PX_WIN_SHIM_POLL_H
#include "pxcompat.h"
#ifndef PX_NFDS_T
#define PX_NFDS_T
typedef unsigned long nfds_t;
#endif
int poll(struct pollfd *fds, nfds_t n, int timeout_ms);
#endif
