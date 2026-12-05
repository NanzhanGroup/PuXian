/* shim/sys/syscall.h —— 裸系统调用在 Windows 不存在（futex 用 Win32 事件替代） */
#ifndef PX_WIN_SHIM_SYS_SYSCALL_H
#define PX_WIN_SHIM_SYS_SYSCALL_H
#include "pxcompat.h"
#ifndef SYS_futex
#define SYS_futex 202
#endif
#endif
