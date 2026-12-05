/* IOCP 可行性探针 v2（W09 / W32，2026-12-01）
 * ------------------------------------------------------------
 * v1 的结论是错的，原因是一个探针自身的设计缺陷：
 *   v1 只把 **accept 套接字** 关联到完成端口，**没有把监听套接字关联**。
 *   Windows 的 AcceptEx 完成包是投递给「监听套接字所关联的完成端口」的，
 *   监听套接字没关联 ⇒ 完成包无处可投 ⇒ GetQueuedCompletionStatus 超时
 *   err=258(WAIT_TIMEOUT)，看起来像「平台不支持 AcceptEx」。
 *   v1 因此在 wine 8.0 上得出「wine 的 AcceptEx 不投完成包」的错误结论。
 *
 * v2 的修正：
 *   1) listen 之后立刻 CreateIoCompletionPort((HANDLE)ls, iocp, key=1, 0)
 *   2) 用 ov 指针校验完成包归属（v1 只校验 key）
 *   3) 取消测试改在「已 accept 且已无数据」的套接字上投递（v1 用在未连接
 *      的 acc[1] 上，且客户端刚发过数据 ⇒ 完成状态是 SUCCESS 而不是 ABORTED，
 *      判据本身就不成立）
 *   4) 显式打印 GQCS 的超时参数，区分「超时」与「完成包错误」
 *
 * 编译：x86_64-w64-mingw32-gcc -O1 -o iocp_probe.exe iocp_probe.c -lws2_32 -lmswsock
 * 运行：pxwin iocp_probe.exe        （退出码 = 失败项数）
 * ------------------------------------------------------------
 *   1) CreateIoCompletionPort 建端口
 *   2) 监听套接字关联完成端口（v2 新增，缺失则 AcceptEx 永远收不到完成包）
 *   3) AcceptEx 异步收连（预投递 2 个）
 *   4) WSARecv 异步收数据 + 完成包取回
 *   5) WSASend 异步发回
 *   6) CancelIoEx 取消在途 recv，完成状态须为 ERROR_OPERATION_ABORTED
 */
#include <stdio.h>
#include <string.h>
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <mswsock.h>

static int nfail = 0;
static void chk(const char* name, int ok, const char* extra) {
    printf("%-46s %s%s%s\n", name, ok ? "PASS" : "FAIL",
           extra ? "  " : "", extra ? extra : "");
    if (!ok) nfail++;
}

typedef struct {
    OVERLAPPED ov;
    SOCKET s;
    char buf[512];
    WSABUF wb;
} ConnCtx;

#define GQCS_WAIT 5000

int main(void) {
    WSADATA w;
    if (WSAStartup(MAKEWORD(2, 2), &w) != 0) { printf("WSAStartup FAIL\n"); return 1; }
    printf("winsock %d.%d\n", LOBYTE(w.wVersion), HIBYTE(w.wVersion));

    HANDLE iocp = CreateIoCompletionPort(INVALID_HANDLE_VALUE, NULL, 0, 0);
    chk("CreateIoCompletionPort", iocp != NULL, NULL);
    if (!iocp) return 1;

    SOCKET ls = WSASocket(AF_INET, SOCK_STREAM, IPPROTO_TCP, NULL, 0, WSA_FLAG_OVERLAPPED);
    chk("WSASocket(WSA_FLAG_OVERLAPPED)", ls != INVALID_SOCKET, NULL);
    if (ls == INVALID_SOCKET) { printf("IOCP RESULT: nfail=%d\n", nfail); return nfail; }

    struct sockaddr_in sa;
    memset(&sa, 0, sizeof sa);
    sa.sin_family = AF_INET;
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    sa.sin_port = 0;
    bind(ls, (struct sockaddr*)&sa, sizeof sa);
    int sl = sizeof sa;
    getsockname(ls, (struct sockaddr*)&sa, &sl);
    chk("listen(loopback)", listen(ls, 8) == 0, NULL);

    /* ★ v2 关键修正：监听套接字必须关联完成端口，否则 AcceptEx 完成包无处投递 */
    HANDLE h1 = CreateIoCompletionPort((HANDLE)ls, iocp, (ULONG_PTR)1, 0);
    chk("CreateIoCompletionPort(listen socket)", h1 != NULL, "key=1 (AcceptEx completions)");

    LPFN_ACCEPTEX pAcceptEx = NULL;
    GUID gAcceptEx = WSAID_ACCEPTEX;
    DWORD nb = 0;
    int rc = WSAIoctl(ls, SIO_GET_EXTENSION_FUNCTION_POINTER, &gAcceptEx, sizeof gAcceptEx,
                      &pAcceptEx, sizeof pAcceptEx, &nb, NULL, NULL);
    chk("WSAIoctl(SIO_GET_EXTENSION_FUNCTION_POINTER)", rc == 0 && pAcceptEx != NULL, NULL);
    if (!pAcceptEx) { printf("IOCP RESULT: nfail=%d\n", nfail); return nfail; }

    SOCKET c1 = socket(AF_INET, SOCK_STREAM, 0);
    SOCKET c2 = socket(AF_INET, SOCK_STREAM, 0);
    chk("client connect x2", connect(c1, (struct sockaddr*)&sa, sizeof sa) == 0 &&
                            connect(c2, (struct sockaddr*)&sa, sizeof sa) == 0, NULL);

    static ConnCtx acc[2];
    static char addrbuf[2][(sizeof(struct sockaddr_in) + 16) * 2];
    int submit_ok = 1;
    for (int i = 0; i < 2; i++) {
        memset(&acc[i], 0, sizeof acc[i]);
        acc[i].s = WSASocket(AF_INET, SOCK_STREAM, IPPROTO_TCP, NULL, 0, WSA_FLAG_OVERLAPPED);
        acc[i].ov.hEvent = NULL;
        DWORD got = 0;
        BOOL ok = pAcceptEx(ls, acc[i].s, addrbuf[i], 0,
                            sizeof(struct sockaddr_in) + 16, sizeof(struct sockaddr_in) + 16,
                            &got, &acc[i].ov);
        DWORD e = WSAGetLastError();
        if (!ok && e != ERROR_IO_PENDING) {
            char msg[64];
            snprintf(msg, sizeof msg, "submit#%d err=%lu", i, (unsigned long)e);
            chk("AcceptEx submit", 0, msg);
            submit_ok = 0;
        }
        /* 后续在这个已接受套接字上做 recv/send，也需要关联（键 1000+i） */
        if (!CreateIoCompletionPort((HANDLE)acc[i].s, iocp, (ULONG_PTR)(1000 + i), 0))
            { chk("CreateIoCompletionPort(accept socket)", 0, NULL); submit_ok = 0; }
    }
    chk("AcceptEx x2 submitted", submit_ok, NULL);

    int acc_done = 0;
    for (int k = 0; k < 2; k++) {
        DWORD bytes = 0;
        ULONG_PTR key = 0;
        LPOVERLAPPED ov = NULL;
        BOOL ok = GetQueuedCompletionStatus(iocp, &bytes, &key, &ov, GQCS_WAIT);
        DWORD ge = GetLastError();
        printf("   [accept completion] ok=%d key=%llu bytes=%lu ov=%p err=%lu%s\n",
               (int)ok, (unsigned long long)key, (unsigned long)bytes, (void*)ov,
               (unsigned long)ge, (ov == NULL && !ok) ? "  <= TIMEOUT, no packet" : "");
        if (ov == &acc[0].ov || ov == &acc[1].ov) acc_done++;
    }
    chk("GetQueuedCompletionStatus(AcceptEx) x2", acc_done == 2, "expect 2 packets");

    /* WSARecv on the first accepted connection */
    memset(&acc[0].ov, 0, sizeof acc[0].ov);
    acc[0].wb.buf = acc[0].buf;
    acc[0].wb.len = sizeof acc[0].buf;
    DWORD flags = 0, recvd = 0;
    int r = WSARecv(acc[0].s, &acc[0].wb, 1, &recvd, &flags, &acc[0].ov, NULL);
    chk("WSARecv submit (async)", (r == SOCKET_ERROR && WSAGetLastError() == WSA_IO_PENDING) || r == 0, NULL);
    send(c1, "ping-iocp", 9, 0);

    DWORD bytes = 0; ULONG_PTR key = 0; LPOVERLAPPED ov = NULL;
    BOOL ok = GetQueuedCompletionStatus(iocp, &bytes, &key, &ov, GQCS_WAIT);
    chk("GetQueuedCompletionStatus(WSARecv)", ok && ov == &acc[0].ov && bytes == 9, NULL);
    if (ok && bytes == 9) printf("    recv: %.*s\n", (int)bytes, acc[0].buf);

    static WSABUF swb; static OVERLAPPED sov;
    memset(&sov, 0, sizeof sov);
    swb.buf = (char*)"pong-iocp";
    swb.len = 9;
    DWORD sent = 0;
    r = WSASend(acc[0].s, &swb, 1, &sent, 0, &sov, NULL);
    BOOL pending = (r == SOCKET_ERROR && WSAGetLastError() == WSA_IO_PENDING);
    if (pending) {
        ok = GetQueuedCompletionStatus(iocp, &bytes, &key, &ov, GQCS_WAIT);
    } else {
        bytes = sent; ok = (r == 0);
    }
    chk("WSASend completion", ok && bytes == 9, NULL);
    char rb[64] = {0};
    int n = recv(c1, rb, sizeof rb - 1, 0);
    chk("client got reply", n == 9 && strcmp(rb, "pong-iocp") == 0, rb);

    /* ---- 排空队列：WSASend 若同步完成，完成包仍会入队（Windows 默认语义），
     *      不排空就会把它当成「取消的完成包」读走（v2 实测踩到：bytes=9 ov 不匹配） ---- */
    for (;;) {
        DWORD db = 0; ULONG_PTR dk = 0; LPOVERLAPPED dov = NULL;
        BOOL dok = GetQueuedCompletionStatus(iocp, &db, &dk, &dov, 0);
        if (!dok && dov == NULL) break;          /* 队列已空 */
        printf("   [drain] stale packet ov=%p bytes=%lu key=%llu\n",
               (void*)dov, (unsigned long)db, (unsigned long long)dk);
    }

    /* ---- CancelIoEx：在「已连接且无数据在途」的 acc[0].s 上投递 recv 再取消 ---- */
    static ConnCtx c3;
    memset(&c3, 0, sizeof c3);
    c3.s = acc[0].s;
    c3.wb.buf = c3.buf;
    c3.wb.len = sizeof c3.buf;
    DWORD f2 = 0, got2 = 0;
    r = WSARecv(c3.s, &c3.wb, 1, &got2, &f2, &c3.ov, NULL);
    if (r == SOCKET_ERROR && WSAGetLastError() == WSA_IO_PENDING) {
        BOOL cx = CancelIoEx((HANDLE)c3.s, &c3.ov);
        DWORD b3 = 0; ULONG_PTR k3 = 0; LPOVERLAPPED o3 = NULL;
        BOOL ok3 = GetQueuedCompletionStatus(iocp, &b3, &k3, &o3, GQCS_WAIT);
        DWORD ge = GetLastError();
        ULONG_PTR internal = (o3 != NULL) ? o3->Internal : 0;
        printf("   [cancel] CancelIoEx=%d  gqcs ok=%d ov=%p (want %p) err=%lu bytes=%lu ov->Internal=0x%llx\n",
               (int)cx, (int)ok3, (void*)o3, (void*)&c3.ov, (unsigned long)ge,
               (unsigned long)b3, (unsigned long long)internal);
        int canceled = (!ok3 && o3 == &c3.ov && (ge == ERROR_OPERATION_ABORTED || internal == 0xC0000120ULL));
        chk("CancelIoEx cancels pending recv", canceled,
            canceled ? "ERROR_OPERATION_ABORTED(995)" : "wrong completion status");
    } else {
        char msg[64];
        snprintf(msg, sizeof msg, "recv did not stay pending (r=%d err=%lu)",
                 r, (unsigned long)WSAGetLastError());
        chk("CancelIoEx cancels pending recv", 0, msg);
    }

    closesocket(c1); closesocket(c2);
    for (int i = 0; i < 2; i++) closesocket(acc[i].s);
    closesocket(ls);
    CloseHandle(iocp);
    WSACleanup();
    printf("IOCP RESULT: nfail=%d\n", nfail);
    printf(nfail == 0 ? "IOCP VERDICT: PASS -- completion ports fully usable here\n"
                      : "IOCP VERDICT: FAIL -- see lines above\n");
    return nfail;
}
