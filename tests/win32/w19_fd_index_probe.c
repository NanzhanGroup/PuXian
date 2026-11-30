// ============================================================
// W19 · 垫片里「按 fd / 信号号直接索引的定长数组」—— 逐项钉住
// ------------------------------------------------------------
// 背景（W18 教训）：wine 的 SOCKET 是**步长 8 的真句柄**（64,72,…,4096,4856），
//   凡是用 `arr[fd]` / `arr[SOCKET]` 的定长数组，第 ~505 个并发套接字起就越界
//   （静默不登记 / 返 EBADF）。W18 清了 g_sock_used[4096] 与 epoll 定长表两处。
//   本轮（W19）继续盘点，找到第三处：
//     · `g_nonblock[PX_MAX_FD=4096]`（fcntl F_SETFL 的 O_NONBLOCK 标志位）
//     · `g_px_sig_handlers[8]`（按信号号索引 ⇒ SIGTERM(15)/SIGBREAK(21) 从未登记）
// 判据：
//   正控：造 N=600 个套接字（SOCKET 值必然越过 4096），逐个 fcntl(F_SETFL,O_NONBLOCK)
//         后 F_GETFL 必须回报 O_NONBLOCK；且 SIGTERM/SIGBREAK 注册后能读回 ⇒ rc=0
//   负控：PX_NB_LEGACY=1 还原旧 4096 值域 ⇒ fd ≥ 4096 必须 EBADF ⇒ rc!=0
// 退出码：0 通过 / 1 不通过 / 2 环境错
// ============================================================
#include "pxcompat.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <winsock2.h>
#include <ws2tcpip.h>

static void dummy_term(int sig) { (void)sig; }   /* 非 NULL：否则读回 NULL 会被当成「相同」假绿 */

int main(int argc, char **argv) {
    int N = argc > 1 ? atoi(argv[1]) : 600;
    WSADATA w;
    if (WSAStartup(MAKEWORD(2, 2), &w) != 0) { printf("WSAStartup FAIL\n"); return 2; }

    /* 为什么要 connect/accept：wine 的 SOCKET 值是**真句柄**，只有绑定内核对象后
     * 才进入 64,72,… 的步长 8 值域；裸 socket() 拿到的是小号内部索引。 */
    SOCKET lsn = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in a;
    memset(&a, 0, sizeof a);
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    a.sin_port = 0;
    if (lsn == INVALID_SOCKET || bind(lsn, (struct sockaddr *)&a, sizeof a) != 0 ||
        listen(lsn, SOMAXCONN) != 0) { printf("listen FAIL errno=%d\n", errno); return 2; }
    int alen = sizeof a;
    getsockname(lsn, (struct sockaddr *)&a, &alen);

    SOCKET *s = (SOCKET *)calloc((size_t)N, sizeof(SOCKET));
    SOCKET *c = (SOCKET *)calloc((size_t)N, sizeof(SOCKET));
    if (!s || !c) { printf("oom\n"); return 2; }

    int nfail = 0, first_high = -1, nhigh = 0;
    for (int i = 0; i < N; i++) {
        c[i] = socket(AF_INET, SOCK_STREAM, 0);
        if (c[i] == INVALID_SOCKET || connect(c[i], (struct sockaddr *)&a, sizeof a) != 0) {
            printf("connect %d FAIL errno=%d\n", i, errno); return 2;
        }
        s[i] = accept(lsn, NULL, NULL);
        if (s[i] == INVALID_SOCKET) { printf("accept %d FAIL errno=%d\n", i, errno); return 2; }
        int fd = (int)s[i];
        if (fd >= 4096) { nhigh++; if (first_high < 0) first_high = fd; }
        if (fcntl(fd, F_SETFL, O_NONBLOCK) != 0) {
            if (nfail < 5) printf("FAIL fcntl(F_SETFL) fd=%d errno=%d\n", fd, errno);
            nfail++;
            continue;
        }
        int fl = fcntl(fd, F_GETFL, 0);
        if (fl < 0 || !(fl & O_NONBLOCK)) {
            if (nfail < 5) printf("FAIL fcntl(F_GETFL) fd=%d fl=%d errno=%d\n", fd, fl, errno);
            nfail++;
        }
    }

    // 信号登记表：SIGTERM(15) / SIGBREAK(21) 曾经因为 >7 而根本没进表
    struct sigaction sa, old;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = dummy_term;
    int sig_bad = 0;
    int sigs[2] = { SIGTERM, SIGBREAK };
    for (int i = 0; i < 2; i++) {
        memset(&old, 0, sizeof old);
        if (sigaction(sigs[i], &sa, NULL) != 0) { sig_bad++; continue; }
        if (sigaction(sigs[i], NULL, &old) != 0 || old.sa_handler != dummy_term) {
            printf("FAIL sigaction readback sig=%d got=%p want=%p\n",
                   sigs[i], (void *)old.sa_handler, (void *)dummy_term);
            sig_bad++;
        }
    }

    printf("sockets=%d high_fd=%d high_count=%d fcntl_fail=%d sig_fail=%d\n",
           N, first_high, nhigh, nfail, sig_bad);

    for (int i = 0; i < N; i++) {
        if (s[i] != INVALID_SOCKET) closesocket(s[i]);
        if (c[i] != INVALID_SOCKET) closesocket(c[i]);
    }
    closesocket(lsn);
    free(s);
    free(c);
    WSACleanup();

    if (nhigh == 0) {
        printf("W19-PROBE ENV-SKIP：本次句柄没越过 4096（未覆盖到该值域）\n");
        return 2;
    }
    if (nfail == 0 && sig_bad == 0) {
        printf("W19-PROBE PASS\n");
        return 0;
    }
    printf("W19-PROBE FAIL\n");
    return 1;
}
