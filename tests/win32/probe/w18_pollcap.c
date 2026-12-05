/* w18_pollcap.c —— 前提自证：WSAPoll 单次调用在 wine 下的 fd 上限
 * 建 N 对回环连接 → 全部放 POLLIN → 向最后一对写 1 字节 → WSAPoll(N, 500ms)
 * 期望：rc=1 且命中下标 N-1。若 rc=SOCKET_ERROR 记录 WSA 错误码。
 * 另外分片对照：把 N 个 fd 按 128 一组分别 poll(0) 看是否命中。
 */
#include <winsock2.h>
#include <ws2tcpip.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
    int N = argc > 1 ? atoi(argv[1]) : 256;
    WSADATA w; WSAStartup(MAKEWORD(2,2), &w);

    SOCKET lsn = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in a; memset(&a, 0, sizeof a);
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    a.sin_port = 0;
    if (bind(lsn, (struct sockaddr*)&a, sizeof a) != 0) { printf("bind err %d\n", WSAGetLastError()); return 2; }
    listen(lsn, SOMAXCONN);
    int alen = sizeof a; getsockname(lsn, (struct sockaddr*)&a, &alen);

    SOCKET *cli = malloc(sizeof(SOCKET)*(size_t)N);
    SOCKET *srv = malloc(sizeof(SOCKET)*(size_t)N);
    for (int i = 0; i < N; i++) {
        cli[i] = socket(AF_INET, SOCK_STREAM, 0);
        if (connect(cli[i], (struct sockaddr*)&a, sizeof a) != 0) { printf("connect %d err %d\n", i, WSAGetLastError()); return 2; }
        srv[i] = accept(lsn, NULL, NULL);
        if (srv[i] == INVALID_SOCKET) { printf("accept %d err %d\n", i, WSAGetLastError()); return 2; }
    }
    /* 关小 buffer，避免写端阻塞 */
    printf("N=%d 建连完成\n", N);

    WSAPOLLFD *p = malloc(sizeof(WSAPOLLFD)*(size_t)N);
    for (int i = 0; i < N; i++) { p[i].fd = srv[i]; p[i].events = POLLIN; p[i].revents = 0; }

    char b = 'x';
    send(cli[N-1], &b, 1, 0);

    DWORD t0 = GetTickCount();
    int rc = WSAPoll(p, (ULONG)N, 500);
    DWORD dt = GetTickCount() - t0;
    if (rc == SOCKET_ERROR) {
        printf("单次 WSAPoll(N=%d) 失败: WSA=%d 耗时=%lums\n", N, WSAGetLastError(), (unsigned long)dt);
    } else {
        int hit = -1, nhit = 0;
        for (int i = 0; i < N; i++) if (p[i].revents) { nhit++; hit = i; }
        printf("单次 WSAPoll(N=%d) rc=%d 命中=%d 最后命中下标=%d(期望%d) 耗时=%lums\n",
               N, rc, nhit, hit, N-1, (unsigned long)dt);
    }

    /* 分片对照：128/片，各自 timeout=0 */
    int hit2 = -1, nh2 = 0;
    for (int s = 0; s < N; s += 128) {
        int n = (N - s < 128) ? (N - s) : 128;
        for (int i = 0; i < n; i++) p[s+i].revents = 0;
        int r = WSAPoll(p + s, (ULONG)n, 0);
        if (r == SOCKET_ERROR) { printf("分片 %d 失败 WSA=%d\n", s/128, WSAGetLastError()); }
        else for (int i = 0; i < n; i++) if (p[s+i].revents) { nh2++; hit2 = s+i; }
    }
    printf("分片 128 轮询(N=%d) 命中=%d 最后命中下标=%d(期望%d)\n", N, nh2, hit2, N-1);

    for (int i = 0; i < N; i++) { closesocket(cli[i]); closesocket(srv[i]); }
    closesocket(lsn);
    WSACleanup();
    return 0;
}
