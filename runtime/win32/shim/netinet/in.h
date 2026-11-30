/* shim/netinet/in.h —— 地址结构与常量来自 winsock2 */
#ifndef PX_WIN_SHIM_NETINET_IN_H
#define PX_WIN_SHIM_NETINET_IN_H
#include "pxcompat.h"
#ifndef IPPROTO_SCTP
#define IPPROTO_SCTP 132
#endif
#ifndef INADDR_LOOPBACK
#define INADDR_LOOPBACK 0x7f000001UL
#endif
#endif
