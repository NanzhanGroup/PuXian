/* shim/netinet/tcp.h —— TCP_NODELAY 等来自 winsock2；补齐缺失项 */
#ifndef PX_WIN_SHIM_NETINET_TCP_H
#define PX_WIN_SHIM_NETINET_TCP_H
#include "pxcompat.h"
#ifndef TCP_KEEPIDLE
#define TCP_KEEPIDLE 4
#endif
#ifndef TCP_KEEPINTVL
#define TCP_KEEPINTVL 5
#endif
#ifndef TCP_KEEPCNT
#define TCP_KEEPCNT 16
#endif
#endif
