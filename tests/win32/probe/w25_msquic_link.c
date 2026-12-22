/* ============================================================
 * W25 探针 D（M531 翻转）：Windows 侧 msquic 是否可链（正控）
 * ------------------------------------------------------------
 * M531 前：④ 是负控 —— mingw 直链 ngtcp2 符号必须失败（Windows 无 QUIC 库）。
 * M531 后（msquic 后端 + 默认开）：④ 翻成正控 —— 链 msquic 必须成功。
 *   若这条变回失败 ⇒「Windows 默认带 QUIC」的前提不成立（该怀疑默认开关/库材料）。
 * 判据：链接成功，产物含 MsQuicOpenVersion（不真跑，台架归 run_w25 ①② 管）。
 * ============================================================ */
#include <winsock2.h>
#include <windows.h>
#include <ws2ipdef.h>
#include <mstcpip.h>
#ifdef __MINGW32__
/* mingw/zig 的 mstcpip.h 只声明 Ex 变体；msquic 的 QuicAddrFromString 调这个（同 runtime_quic_msquic.c） */
LONG NTAPI RtlIpv6StringToAddressA(PCSTR S, PCSTR *Terminator, IN6_ADDR *Addr);
#endif
#define QUIC_API_ENABLE_PREVIEW_FEATURES 1
#include "sal_compat.h"
#include "msquic.h"

int main(void) {
    const QUIC_API_TABLE *mq = 0;
    QUIC_STATUS st = MsQuicOpenVersion(QUIC_API_VERSION_2, (const void **)&mq);
    return (int)(st != 0);
}
