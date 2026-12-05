/* shim/sys/un.h —— AF_UNIX：Win10 1803+ 原生支持；老系统由调用方降级 */
#ifndef PX_WIN_SHIM_SYS_UN_H
#define PX_WIN_SHIM_SYS_UN_H
#include "pxcompat.h"
#ifndef UNIX_PATH_MAX
#define UNIX_PATH_MAX 108
#endif
struct sockaddr_un {
    unsigned short sun_family;
    char sun_path[UNIX_PATH_MAX];
};
#endif
