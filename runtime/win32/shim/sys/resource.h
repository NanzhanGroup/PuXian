/* shim/sys/resource.h —— setrlimit/getrusage 为显式桩（沙箱要响亮报错） */
#ifndef PX_WIN_SHIM_SYS_RESOURCE_H
#define PX_WIN_SHIM_SYS_RESOURCE_H
#include "pxcompat.h"
#ifndef RLIMIT_AS
#define RLIMIT_AS     9
#define RLIMIT_CORE   4
#define RLIMIT_NOFILE 7
#define RLIMIT_CPU    0
#define RLIM_INFINITY (~0ULL)
#endif
struct rlimit { unsigned long long rlim_cur, rlim_max; };
#define RUSAGE_SELF 0
#define RUSAGE_CHILDREN (-1)
#endif
