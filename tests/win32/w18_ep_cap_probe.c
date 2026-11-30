// ============================================================
// W18 · epoll 模拟的 fd 容量边界（判据自证 + 负控）
// ------------------------------------------------------------
// 为什么测：W17 遗留「700 突发 576 ok / 124 timeout」，怀疑是
//   runtime/win32/shim/win32_compat.c 的 PX_EP_MAX_ITEM=256
//   （WSAPoll 模拟的单实例 fd 上限）导致登记失败 → 拿不到事件。
//   实测结论（见 docs/W18_EP_SCALE.md）：
//     ① WSAPoll 本身在 wine 下 1024 个 fd 正常（probe/w18_pollcap.c）；
//     ② http_serve 根本不走 epoll（连接线程池 + 每连接阻塞 read），
//        所以 700 突发与 epoll 容量无关 —— 该假设被否证；
//     ③ 但「定长 256」这个限制本身真实存在，本用例把它钉住：
//        注册表已改成堆分配按需扩容（上限 65536，PX_EP_ITEMS 可收紧）。
// 判据：
//   正控：ADD N（默认 700）必须全成功，且向最后一对写字节后
//         epoll_wait 能收到 EPOLLIN（data.u64 对上）。
//   负控：PX_EP_ITEMS=256 时第 257 个 ADD 必须 ENOSPC，
//         且 epoll_wait 收不到第 700 条的事件 ⇒ 用例必须红。
// 退出码：0 通过 / 1 不通过 / 2 环境错
// ============================================================
#include "pxcompat.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <winsock2.h>
#include <ws2tcpip.h>

int main(int argc, char **argv) {
    int N = argc > 1 ? atoi(argv[1]) : 700;
    WSADATA w;
    WSAStartup(MAKEWORD(2, 2), &w);

    SOCKET lsn = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in a;
    memset(&a, 0, sizeof a);
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    a.sin_port = 0;
    if (bind(lsn, (struct sockaddr *)&a, sizeof a) != 0) { printf("bind FAIL\n"); return 2; }
    listen(lsn, SOMAXCONN);
    int alen = sizeof a;
    getsockname(lsn, (struct sockaddr *)&a, &alen);

    SOCKET *cli = malloc(sizeof(SOCKET) * (size_t)N);
    SOCKET *srv = malloc(sizeof(SOCKET) * (size_t)N);

    int ep = epoll_create1(0);
    if (ep < 0) { printf("epoll_create1 FAIL errno=%d\n", errno); return 2; }

    int added = 0, fail_at = -1, fail_errno = 0;
    for (int i = 0; i < N; i++) {
        cli[i] = socket(AF_INET, SOCK_STREAM, 0);
        if (connect(cli[i], (struct sockaddr *)&a, sizeof a) != 0) { printf("connect %d FAIL\n", i); return 2; }
        srv[i] = accept(lsn, NULL, NULL);
        if (srv[i] == INVALID_SOCKET) { printf("accept %d FAIL\n", i); return 2; }
        struct epoll_event ev;
        memset(&ev, 0, sizeof ev);
        ev.events = EPOLLIN;
        ev.data.u64 = 0xA500000000000000ULL | (unsigned long long)i;
        if (epoll_ctl(ep, EPOLL_CTL_ADD, (int)srv[i], &ev) != 0) {
            if (fail_at < 0) { fail_at = i; fail_errno = errno; }
            continue;
        }
        added++;
    }

    printf("SOCKET 样本: srv[0]=%lld srv[503]=%lld srv[504]=%lld srv[%d]=%lld (PX_MAX_SOCK=4096)\n",
           (long long)srv[0], (long long)srv[503< N?503:N-1], (long long)srv[504<N?504:N-1], N-1, (long long)srv[N-1]);
    printf("N=%d added=%d 首个失败下标=%d errno=%d(%s)\n",
           N, added, fail_at, fail_errno,
           fail_errno == ENOSPC ? "ENOSPC" : (fail_errno ? "其他" : "-"));

    // 向**最后一对**写 1 字节：只有它被登记成功时才该被唤醒
    char b = 'x';
    send(cli[N - 1], &b, 1, 0);

    struct epoll_event *evs = malloc(sizeof(struct epoll_event) * (size_t)N);
    int rc = epoll_wait(ep, evs, N, 300);
    int hit = 0;
    for (int i = 0; i < rc; i++) {
        unsigned long long tag = evs[i].data.u64;
        if (i < 4)
            printf("  事件[%d] fd=%llu events=0x%x\n", i, tag & 0xFFFFFFFFULL, evs[i].events);
        if ((tag & 0xFFFFFFFFULL) == (unsigned long long)(N - 1) &&
            (evs[i].events & EPOLLIN)) hit = 1;
    }
    printf("epoll_wait rc=%d 命中最后一条=%s\n", rc, hit ? "yes" : "no");

    for (int i = 0; i < N; i++) { closesocket(cli[i]); closesocket(srv[i]); }
    closesocket(lsn);
    WSACleanup();

    // 判据：全登记 + 事件命中
    if (added == N && hit) return 0;
    return 1;
}
