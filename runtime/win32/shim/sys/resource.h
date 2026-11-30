/* shim/sys/resource.h —— setrlimit/getrusage 为显式桩（沙箱要响亮报错） */
#ifndef PX_WIN_SHIM_SYS_RESOURCE_H
#define PX_WIN_SHIM_SYS_RESOURCE_H
#include "pxcompat.h"
/* RLIMIT_* 与 struct rlimit 由 pxcompat.h 定义（同一守卫，避免重复定义） */
#define RUSAGE_SELF 0
#define RUSAGE_CHILDREN (-1)
#endif
