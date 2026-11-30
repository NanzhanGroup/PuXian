/* shim/sys/wait.h —— 无 fork，宏只为让既有判断式编译通过 */
#ifndef PX_WIN_SHIM_SYS_WAIT_H
#define PX_WIN_SHIM_SYS_WAIT_H
#include "pxcompat.h"
#ifndef WNOHANG
#define WNOHANG 1
#endif
#ifndef WIFEXITED
#define WIFEXITED(s)   (((s) & 0x7f) == 0)
#define WEXITSTATUS(s) (((s) >> 8) & 0xff)
#define WIFSIGNALED(s) (((s) & 0x7f) != 0)
#define WTERMSIG(s)    ((s) & 0x7f)
#endif
#endif
