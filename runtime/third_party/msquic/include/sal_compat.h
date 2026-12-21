/* SAL 注解吞掉：mingw-w64 的 sal.h 缺 msquic.h 用到的这些注解宏（Windows SDK 才有）。
   只为让 msquic.h 在 mingw-gcc 下能编过，注解对代码生成零影响。 */
#pragma once
#ifndef _Pre_defensive_
#define _Pre_defensive_
#endif
#ifndef _IRQL_requires_max_
#define _IRQL_requires_max_(x)
#endif
#ifndef _At_
#define _At_(a)
#endif
#ifndef _At_buffer_
#define _At_buffer_(...)
#endif
#ifndef _Check_return_
#define _Check_return_
#endif
#ifndef _Field_range_
#define _Field_range_(a,b)
#endif
#ifndef _Field_size_
#define _Field_size_(x)
#endif
#ifndef _Field_size_opt_
#define _Field_size_opt_(x)
#endif
#ifndef _Field_size_bytes_
#define _Field_size_bytes_(x)
#endif
#ifndef _Field_size_bytes_opt_
#define _Field_size_bytes_opt_(x)
#endif
#ifndef _Field_z_
#define _Field_z_
#endif
#ifndef _Function_class_
#define _Function_class_(x)
#endif
#ifndef _In_
#define _In_
#endif
#ifndef _In_opt_
#define _In_opt_
#endif
#ifndef _Inout_
#define _Inout_
#endif
#ifndef _In_z_
#define _In_z_
#endif
#ifndef _In_reads_
#define _In_reads_(x)
#endif
#ifndef _In_reads_or_z_opt_
#define _In_reads_or_z_opt_(x)
#endif
#ifndef _In_reads_bytes_
#define _In_reads_bytes_(x)
#endif
#ifndef _In_reads_bytes_opt_
#define _In_reads_bytes_opt_(x)
#endif
#ifndef _Out_
#define _Out_
#endif
#ifndef _Outptr_
#define _Outptr_
#endif
#ifndef _Out_writes_
#define _Out_writes_(x)
#endif
#ifndef _Out_writes_bytes_
#define _Out_writes_bytes_(x)
#endif
#ifndef _Out_writes_bytes_opt_
#define _Out_writes_bytes_opt_(x)
#endif
#ifndef _Success_
#define _Success_(x)
#endif
#ifndef _When_
#define _When_(a,b)
#endif
#ifndef _Curr_
#define _Curr_
#endif
#ifndef _Param_
#define _Param_(x)
#endif
#ifndef _Reserved_
#define _Reserved_
#endif
#ifndef _Iter_
#define _Iter_
#endif
#ifndef __drv_allocatesMem
#define __drv_allocatesMem(x)
#endif
#ifndef __drv_freesMem
#define __drv_freesMem(x)
#endif
