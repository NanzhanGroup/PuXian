/* shim/spawn.h —— POSIX spawn：**真实现**（CreateProcess + 句柄列表）
 * 句柄只有 4 字节：内部存 1 起的槽号，真正的动作链表在 win32_compat.c 里。
 * fork 仍为显式桩（Windows 无「复制地址空间」）。 */
#ifndef PX_WIN_SHIM_SPAWN_H
#define PX_WIN_SHIM_SPAWN_H
#include "pxcompat.h"
typedef struct { int __opaque; } posix_spawn_file_actions_t;
typedef struct { int __opaque; } posix_spawnattr_t;
#endif
