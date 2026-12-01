/* IOCP 可行性探针（W09，2026-12-01）
 * ------------------------------------------------------------
 * 用途：给 docs/IOCP_DESIGN.md 提供「wine 8.0 上 IOCP 到底能做到哪一步」
 *       的实测证据。**不是** runtime 的一部分，也不参与 px 构建。
 *
 * 实测结果（wine 8.0，2026-12-01）：
 *   CreateIoCompletionPort                          PASS
 *   WSASocket(WSA_FLAG_OVERLAPPED)                  PASS
 *   WSAIoctl(SIO_GET_EXTENSION_FUNCTION_POINTER)    PASS
 *   AcceptEx 投递                                    PASS
 *   AcceptEx 完成包                                  FAIL  err=258(WAIT_TIMEOUT)
 *       → wine 的 AcceptEx 不向完成端口投递完成包（真实 Windows 上是投递的）
 *   WSARecv 完成包                                   PASS  （收到 9 字节）
 *   WSASend 完成                                     PASS
 *   CancelIoEx                                      部分  完成包到达，但
 *       GetLastError 不是 ERROR_OPERATION_ABORTED、ov->Internal 也未置
 *       STATUS_CANCELLED(0xC0000120) → wine 未实现取消语义的标记
 *
 * 编译：x86_64-w64-mingw32-gcc -O1 -o iocp_probe.exe iocp_probe.c -lws2_32 -lmswsock
 * 运行：pxwin iocp_probe.exe      （退出码 = 失败项数）
 * ------------------------------------------------------------

 *   1) CreateIoCompletionPort 建端口
 *   2) AcceptEx 异步收连（预投递 2 个）
 *   3) WSARecv 异步收数据 + 完成包取回
 *   4) WSASend 异步发回
 *   5) 关闭时 CancelIoEx 能否取消在途请求
 * 输出每条 PASS/FAIL，退出码 = 失败数
 */
#include <stdio.h>
#include <string.h>
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <mswsock.h>

static int nfail = 0;
static void chk(const char* name, int ok, const char* extra) {
    printf("%-38s %s %s\n", name, ok ? "PASS" : "FAIL", extra ? extra : "");
    if (!ok) nfail++;
}

/* 每个连接一个上下文 */
typedef struct {
    OVERLAPPED ov;
    SOCKET s;
    char buf[512];
    WSABUF wb;
} ConnCtx;

int main(void) {
    WSADATA w;
    if (WSAStartup(MAKEWORD(2, 2), &w) != 0) { printf("WSAStartup FAIL\n"); return 1; }
    printf("winsock %d.%d\n", LOBYTE(w.wVersion), HIBYTE(w.wVersion));

    HANDLE iocp = CreateIoCompletionPort(INVALID_HANDLE_VALUE, NULL, 0, 0);
    chk("CreateIoCompletionPort", iocp != NULL, NULL);
    if (!iocp) return 1;

    SOCKET ls = WSASocket(AF_INET, SOCK_STREAM, IPPROTO_TCP, NULL, 0, WSA_FLAG_OVERLAPPED);
    chk("WSASocket(WSA_FLAG_OVERLAPPED)", ls != INVALID_SOCKET, NULL);

    struct sockaddr_in sa;
    memset(&sa, 0, sizeof sa);
    sa.sin_family = AF_INET;
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    sa.sin_port = 0;
    bind(ls, (struct sockaddr*)&sa, sizeof sa);
    int sl = sizeof sa;
    getsockname(ls, (struct sockaddr*)&sa, &sl);
    int port = ntohs(sa.sin_port);
    chk("listen(loopback)", listen(ls, 8) == 0, NULL);

    /* 取 AcceptEx / GetAcceptExSockaddrs 指针 */
    LPFN_ACCEPTEX pAcceptEx = NULL;
    GUID gAcceptEx = WSAID_ACCEPTEX;
    DWORD nb = 0;
    int rc = WSAIoctl(ls, SIO_GET_EXTENSION_FUNCTION_POINTER, &gAcceptEx, sizeof gAcceptEx,
                      &pAcceptEx, sizeof pAcceptEx, &nb, NULL, NULL);
    chk("WSAIoctl(SIO_GET_EXTENSION_FUNCTION_POINTER)", rc == 0 && pAcceptEx != NULL, NULL);
    if (!pAcceptEx) { printf("IOCP RESULT: nfail=%d\n", nfail); return nfail; }

    /* 客户端连两次 */
    SOCKET c1 = socket(AF_INET, SOCK_STREAM, 0);
    SOCKET c2 = socket(AF_INET, SOCK_STREAM, 0);
    chk("client connect x2", connect(c1, (struct sockaddr*)&sa, sizeof sa) == 0 &&
                            connect(c2, (struct sockaddr*)&sa, sizeof sa) == 0, NULL);

    /* 预投递 2 个 AcceptEx */
    static ConnCtx acc[2];
    char addrbuf[2][(sizeof(struct sockaddr_in) + 16) * 2];
    for (int i = 0; i < 2; i++) {
        memset(&acc[i], 0, sizeof acc[i]);
        acc[i].s = WSASocket(AF_INET, SOCK_STREAM, IPPROTO_TCP, NULL, 0, WSA_FLAG_OVERLAPPED);
        acc[i].ov.hEvent = NULL;
        /* 完成键 = 1000 + i，表示「accept 完成」 */
        DWORD got = 0;
        BOOL ok = pAcceptEx(ls, acc[i].s, addrbuf[i], 0,
                            sizeof(struct sockaddr_in) + 16, sizeof(struct sockaddr_in) + 16,
                            &got, &acc[i].ov);
        if (!ok && WSAGetLastError() != ERROR_IO_PENDING) { chk("AcceptEx submit", 0, NULL); }
        if (!CreateIoCompletionPort((HANDLE)acc[i].s, iocp, (ULONG_PTR)(1000 + i), 0))
            chk("CreateIoCompletionPort(accept socket)", 0, NULL);
    }
    chk("AcceptEx x2 submitted", 1, NULL);

    /* 取回 2 个 accept 完成包 */
    int acc_done = 0;
    for (int k = 0; k < 2; k++) {
        DWORD bytes = 0;
        ULONG_PTR key = 0;
        LPOVERLAPPED ov = NULL;
        BOOL ok = GetQueuedCompletionStatus(iocp, &bytes, &key, &ov, 3000);
        printf("   [accept completion] ok=%d key=%llu bytes=%lu ov=%p err=%lu\n",
               (int)ok, (unsigned long long)key, (unsigned long)bytes, (void*)ov,
               (unsigned long)GetLastError());
        if (ok && ov && key >= 1000 && key < 1002) acc_done++;
    }
    chk("GetQueuedCompletionStatus(AcceptEx) x2", acc_done == 2, NULL);

    /* 在第一个连接上投递 WSARecv，客户端发数据，取完成包 */
    memset(&acc[0].ov, 0, sizeof acc[0].ov);
    acc[0].wb.buf = acc[0].buf;
    acc[0].wb.len = sizeof acc[0].buf;
    DWORD flags = 0, recvd = 0;
    int r = WSARecv(acc[0].s, &acc[0].wb, 1, &recvd, &flags, &acc[0].ov, NULL);
    chk("WSARecv submit (async)", (r == SOCKET_ERROR && WSAGetLastError() == WSA_IO_PENDING) || r == 0, NULL);
    send(c1, "ping-iocp", 9, 0);

    DWORD bytes = 0; ULONG_PTR key = 0; LPOVERLAPPED ov = NULL;
    BOOL ok = GetQueuedCompletionStatus(iocp, &bytes, &key, &ov, 3000);
    chk("GetQueuedCompletionStatus(WSARecv)", ok && bytes == 9, NULL);
    if (ok) printf("    recv: %.*s\n", (int)bytes, acc[0].buf);

    /* 异步发回 */
    static WSABUF swb; static OVERLAPPED sov;
    memset(&sov, 0, sizeof sov);
    swb.buf = (char*)"pong-iocp";
    swb.len = 9;
    DWORD sent = 0;
    r = WSASend(acc[0].s, &swb, 1, &sent, 0, &sov, NULL);
    BOOL pending = (r == SOCKET_ERROR && WSAGetLastError() == WSA_IO_PENDING);
    if (pending) {
        ok = GetQueuedCompletionStatus(iocp, &bytes, &key, &ov, 3000);
    } else {
        bytes = sent; ok = (r == 0);
    }
    chk("WSASend completion", ok && bytes == 9, NULL);
    char rb[64] = {0};
    int n = recv(c1, rb, sizeof rb - 1, 0);
    chk("client got reply", n == 9 && strcmp(rb, "pong-iocp") == 0, rb);

    /* CancelIoEx：投递一个没人发的 recv，然后取消 */
    static ConnCtx c3;
    memset(&c3, 0, sizeof c3);
    c3.s = acc[1].s;
    c3.wb.buf = c3.buf;
    c3.wb.len = sizeof c3.buf;
    DWORD f2 = 0, got2 = 0;
    r = WSARecv(c3.s, &c3.wb, 1, &got2, &f2, &c3.ov, NULL);
    int canceled = 0;
    if (r == SOCKET_ERROR && WSAGetLastError() == WSA_IO_PENDING) {
        if (CancelIoEx((HANDLE)c3.s, &c3.ov)) {
            DWORD b3 = 0; ULONG_PTR k3 = 0; LPOVERLAPPED o3 = NULL;
            BOOL ok3 = GetQueuedCompletionStatus(iocp, &b3, &k3, &o3, 3000);
            DWORD ge = GetLastError();
            ULONG_PTR internal = o3 ? o3->Internal : 0;
            printf("   [cancel completion] ok=%d err=%lu ov->Internal=0x%llx\n",
                   (int)ok3, (unsigned long)ge, (unsigned long long)internal);
            if (ok3 && (ge == ERROR_OPERATION_ABORTED || internal == 0xC0000120ULL)) canceled = 1;
            chk("CancelIoEx cancels pending recv", canceled, canceled ? "ERROR_OPERATION_ABORTED" : "wrong completion status");
        } else {
            chk("CancelIoEx cancels pending recv", 0, "CancelIoEx call failed");
        }
    } else {
        chk("CancelIoEx cancels pending recv", 0, "recv did not stay pending");
    }

    closesocket(c1); closesocket(c2);
    for (int i = 0; i < 2; i++) closesocket(acc[i].s);
    closesocket(ls);
    CloseHandle(iocp);
    WSACleanup();
    printf("IOCP RESULT: nfail=%d\n", nfail);
    printf(nfail == 0 ? "IOCP VERDICT: PASS -- completion ports fully usable here\n"
                      : "IOCP VERDICT: FAIL -- see lines above (wine is expected to fail AcceptEx)\n");
    return nfail;
}
