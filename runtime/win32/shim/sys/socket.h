/* shim/sys/socket.h —— winsock2 转发 + POSIX 命名补齐
 * 句柄：SOCKET(64 位) 的**有效值恒在 32 位内**（Windows 句柄互操作保证）
 *       ⇒ 放进 int 无损，runtime 全程 int fd 的写法无需改动。 */
#ifndef PX_WIN_SHIM_SYS_SOCKET_H
#define PX_WIN_SHIM_SYS_SOCKET_H
#include "pxcompat.h"
typedef int socklen_t_px;
#ifndef AF_UNIX
#define AF_UNIX 1
#define AF_LOCAL 1
#define PF_UNIX AF_UNIX
#endif
#ifndef MSG_NOSIGNAL
#define MSG_NOSIGNAL 0          /* winsock 无 SIGPIPE，等价于恒开启 */
#endif
#ifndef MSG_DONTWAIT
#define MSG_DONTWAIT 0          /* 用 ioctlsocket(FIONBIO) 代替，见 px_win_recv */
#endif
#ifndef SHUT_RD
#define SHUT_RD   0
#define SHUT_WR   1
#define SHUT_RDWR 2
#endif
#ifndef SO_REUSEPORT
#define SO_REUSEPORT SO_REUSEADDR
#endif
#endif
