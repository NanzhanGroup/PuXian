/* shim/netdb.h —— getaddrinfo/freeaddrinfo/gai_strerror 由 ws2tcpip 提供 */
#ifndef PX_WIN_SHIM_NETDB_H
#define PX_WIN_SHIM_NETDB_H
#include "pxcompat.h"
#ifndef EAI_NODATA
#define EAI_NODATA EAI_NONAME
#endif
#ifndef EAI_ADDRFAMILY
#define EAI_ADDRFAMILY EAI_FAMILY
#endif
#endif
