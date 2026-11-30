/* shim/spawn.h —— POSIX spawn：Windows 上为显式桩（fork 语义不可映射） */
#ifndef PX_WIN_SHIM_SPAWN_H
#define PX_WIN_SHIM_SPAWN_H
#include "pxcompat.h"
typedef struct { int __opaque; } posix_spawn_file_actions_t;
typedef struct { int __opaque; } posix_spawnattr_t;
#endif
