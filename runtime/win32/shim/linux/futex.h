/* shim/linux/futex.h —— futex 常量占位（win32_compat.c 用 Win32 同步对象实现等待） */
#ifndef PX_WIN_SHIM_LINUX_FUTEX_H
#define PX_WIN_SHIM_LINUX_FUTEX_H
#include "pxcompat.h"
#ifndef FUTEX_PRIVATE_FLAG
#define FUTEX_PRIVATE_FLAG 128
#endif
#define FUTEX_WAIT_PRIVATE (FUTEX_WAIT | FUTEX_PRIVATE_FLAG)
#define FUTEX_WAKE_PRIVATE (FUTEX_WAKE | FUTEX_PRIVATE_FLAG)
#endif
