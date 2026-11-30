/* shim/sys/epoll.h —— epoll 语义由 WSAPoll + PeekNamedPipe 模拟（水平触发）
 * epoll_create1/epoll_ctl/epoll_wait 均为**真实现**（见 win32_compat.c 第 4 节）：
 *   套接字走 WSAPoll（真等待），管道/控制台走 PeekNamedPipe；EPOLLET 按 LT 处理。
 * 限制：单实例 ≤256 fd；不支持 eventfd/signalfd。 */
#ifndef PX_WIN_SHIM_SYS_EPOLL_H
#define PX_WIN_SHIM_SYS_EPOLL_H
#include "pxcompat.h"
/* 类型与原型都在 pxcompat.h（实现文件只包含它，必须能见到完整定义） */
#endif
