/* ============================================================================
 * win_loadgen.c —— Windows 原生 keep-alive HTTP 压测器（零依赖，单 exe）
 * ----------------------------------------------------------------------------
 * 为什么需要它（W33）：
 *   之前所有并发/时延门（W15~W24）都用 python3 脚本驱动。python3 在**真机**
 *   上不一定有，而 wine 台架的 wineserver 是单线程分派器（docs/W25_GATE_AUDIT.md
 *   §2.7 / W30），绝对时延结构性不可判 —— 真机基线只能靠真机上跑的东西取。
 *   所以把一个最小的压测器编成 PE，解压即用（不装 python、不装运行时）。
 *
 * 设计取舍（都是踩过的坑）：
 *   1. **必须校验响应体**：只数「连上了」会把 500/空响应算成成功（W25 的教训：
 *      判据不成立 ≠ 代码没问题）。ok 的定义 = 状态码 200 **且** 响应体含 -m 指定的标记。
 *   2. **一个连接 r 次请求（keep-alive）**：这是 px_serve 的真实形态；每次新建连接
 *      测的是 accept，不是服务端处理。
 *   3. **失败不重试**：重试会把「服务端拒绝/超时」洗成成功（W29 探针里专门
 *      自证过这一点）。连接失败按 r 次全算 bad，让数字难看但诚实。
 *   4. **自己存基线、自己比**：`-save/-check` 同一文件，先读后写。判据是**相对**的
 *      （p99 ≤ 基线×tol + 20ms），因为绝对阈值依赖具体机器。
 *   5. 输出一行 KEY=VALUE，方便 .cmd 解析；退出码 0 全好 / 1 有 bad / 3 比基线失败
 *      / 2 参数或 IO 错。
 *
 * 用法：
 *   win_loadgen.exe -p 18099 -c 100 -r 10 -u /index.html
 *                   [-m PX-BASE] [-h 127.0.0.1] [-t 10000] [-wait 20]
 *                   [-save base\c100.txt] [-check base\c100.txt] [-tol 2.0] [-quiet]
 * 退出码：0 / 1 / 2 / 3（见上）
 * ==========================================================================*/
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#pragma comment(lib, "ws2_32.lib")

#define LG_VER "0.1.3"
#define LG_BUF 65536

typedef struct {
    const char *host;
    const char *path;
    const char *marker;
    int port;
    int nreq;
    int timeout_ms;
    int idx;
    volatile LONG *ready;
    volatile LONG *go;
    double *lat;          /* [idx*nreq + i]，只写 ok 的下标 */
    int ok;
    int bad;
    int failconn;
    char err[96];
} Job;

static double g_freq = 0.0;

static double now_s(void) {
    LARGE_INTEGER c;
    QueryPerformanceCounter(&c);
    return (double)c.QuadPart / g_freq;
}

static int cmp_double(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    if (x < y) return -1;
    if (x > y) return 1;
    return 0;
}

/* 找 "\r\n\r\n"，返回「头部结束之后」的下标；未找到返回 -1 */
static int hdr_end(const char *b, int n) {
    for (int i = 3; i < n; i++) {
        if (b[i - 3] == '\r' && b[i - 2] == '\n' && b[i - 1] == '\r' && b[i] == '\n')
            return i + 1;
    }
    return -1;
}

/* 解析状态码；失败返回 -1 */
static int parse_status(const char *b, int n) {
    if (n < 12) return -1;
    if (strncmp(b, "HTTP/", 5) != 0) return -1;
    const char *sp = strchr(b, ' ');
    if (!sp) return -1;
    return atoi(sp + 1);
}

/* 解析 Content-Length（大小写不敏感）；没有则返回 -1 */
static int parse_clen(const char *b, int n) {
    for (int i = 0; i + 15 < n; i++) {
        if (!_strnicmp(b + i, "content-length:", 15)) {
            return atoi(b + i + 15);
        }
    }
    return -1;
}

/* 在 [s,e) 里找标记 */
static int has_marker(const char *b, int s, int e, const char *m) {
    if (!m || !*m) return 1;
    int ml = (int)strlen(m);
    for (int i = s; i + ml <= e; i++) {
        if (!memcmp(b + i, m, (size_t)ml)) return 1;
    }
    return 0;
}

/* 收一个完整响应（keep-alive 顺序请求）。buf 里保留未消费的余留字节。
 * 返回 0 成功，-1 失败（err 里写原因） */
static int read_one(SOCKET s, char *buf, int *plen, int cap, const char *marker, char *err) {
    int guard = 0;
    int he = -1;
    while (he < 0) {
        he = hdr_end(buf, *plen);
        if (he >= 0) break;
        if (*plen >= cap - 1) { snprintf(err, 96, "hdr too long"); return -1; }
        int r = recv(s, buf + *plen, cap - *plen - 1, 0);
        if (r <= 0) { snprintf(err, 96, "recv hdr=%d", WSAGetLastError()); return -1; }
        *plen += r;
        if (++guard > 4096) { snprintf(err, 96, "hdr stall"); return -1; }
    }
    buf[*plen] = 0;
    int st = parse_status(buf, *plen);
    if (st != 200) { snprintf(err, 96, "status=%d", st); return -1; }
    int cl = parse_clen(buf, he);
    if (cl < 0) { snprintf(err, 96, "no content-length"); return -1; }
    int need = he + cl;
    if (need > cap - 1) { snprintf(err, 96, "body too big (%d)", cl); return -1; }
    while (*plen < need) {
        int r = recv(s, buf + *plen, cap - *plen - 1, 0);
        if (r <= 0) { snprintf(err, 96, "recv body=%d", WSAGetLastError()); return -1; }
        *plen += r;
        if (++guard > 8192) { snprintf(err, 96, "body stall"); return -1; }
    }
    if (!has_marker(buf, he, need, marker)) { snprintf(err, 96, "marker missing"); return -1; }
    /* 消费掉本次响应，保留余留 */
    int left = *plen - need;
    if (left > 0) memmove(buf, buf + need, (size_t)left);
    *plen = left;
    return 0;
}

static SOCKET dial(const char *host, int port, int timeout_ms) {
    SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (s == INVALID_SOCKET) return INVALID_SOCKET;
    DWORD to = (DWORD)(timeout_ms > 0 ? timeout_ms : 10000);
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, (const char *)&to, sizeof(to));
    setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, (const char *)&to, sizeof(to));
    int one = 1;
    setsockopt(s, IPPROTO_TCP, TCP_NODELAY, (const char *)&one, sizeof(one));
    struct sockaddr_in a;
    memset(&a, 0, sizeof(a));
    a.sin_family = AF_INET;
    a.sin_port = htons((u_short)port);
    a.sin_addr.s_addr = inet_addr(host);
    if (a.sin_addr.s_addr == INADDR_NONE) { closesocket(s); return INVALID_SOCKET; }
    if (connect(s, (struct sockaddr *)&a, sizeof(a)) != 0) { closesocket(s); return INVALID_SOCKET; }
    return s;
}

static DWORD WINAPI worker(LPVOID p) {
    Job *j = (Job *)p;
    InterlockedIncrement(j->ready);
    while (!*j->go) Sleep(1);

    char req[512];
    int rl = snprintf(req, sizeof(req),
        "GET %s HTTP/1.1\r\nHost: %s:%d\r\nUser-Agent: px-win-loadgen/" LG_VER
        "\r\nConnection: keep-alive\r\n\r\n",
        j->path, j->host, j->port);

    SOCKET s = dial(j->host, j->port, j->timeout_ms);
    if (s == INVALID_SOCKET) {
        j->failconn = 1;
        j->bad = j->nreq;
        snprintf(j->err, sizeof(j->err), "connect fail %d", WSAGetLastError());
        return 0;
    }

    char *buf = (char *)malloc(LG_BUF);
    if (!buf) { closesocket(s); j->bad = j->nreq; return 0; }
    int blen = 0;

    for (int i = 0; i < j->nreq; i++) {
        int sent = 0;
        while (sent < rl) {
            int w = send(s, req + sent, rl - sent, 0);
            if (w <= 0) { snprintf(j->err, sizeof(j->err), "send=%d", WSAGetLastError()); goto fail; }
            sent += w;
        }
        double t0 = now_s();
        if (read_one(s, buf, &blen, LG_BUF, j->marker, j->err) != 0) goto fail;
        j->lat[j->idx * j->nreq + i] = now_s() - t0;
        j->ok++;
        continue;
    fail:
        j->bad += (j->nreq - i);      /* 剩余请求一并算 bad：不重试、不美化 */
        break;
    }

    free(buf);
    closesocket(s);
    return 0;
}

/* WaitForMultipleObjects 一次最多只等 MAXIMUM_WAIT_OBJECTS(64) 个句柄。
 * 真机实测（W34）：传 80 立刻返回 WAIT_FAILED，而 0.1.0 没看返回值 ⇒
 * wall=0.000、ok=0、bad=0，然后按 rc=0 「成功」收工，把 c>=65 的所有档
 * 静默变成「0 请求」。c=150 还会因为主线程先退出、worker 仍往 free 过的
 * lat 里写而 0xC0000005 崩溃。所以必须分块等，且必须看返回值。 */
static int join_all(HANDLE *th, int n) {
    int i = 0;
    while (i < n) {
        DWORD cnt = (DWORD)((n - i > MAXIMUM_WAIT_OBJECTS) ? MAXIMUM_WAIT_OBJECTS : (n - i));
        DWORD w = WaitForMultipleObjects(cnt, th + i, TRUE, INFINITE);
        if (w == WAIT_FAILED) return -(int)GetLastError();
        i += (int)cnt;
    }
    return 0;
}

static int read_kv(const char *file, const char *key, double *out) {
    FILE *f = fopen(file, "r");
    if (!f) return -1;
    char line[256];
    int found = -1;
    size_t kl = strlen(key);
    while (fgets(line, sizeof(line), f)) {
        if (!strncmp(line, key, kl) && line[kl] == '=') { *out = atof(line + kl + 1); found = 0; break; }
    }
    fclose(f);
    return found;
}

static void usage(void) {
    fprintf(stderr,
        "win_loadgen " LG_VER " — Windows 原生 keep-alive HTTP 压测器\n"
        "  -p PORT   目标端口（默认 18099）\n"
        "  -h HOST   目标地址（默认 127.0.0.1）\n"
        "  -c N      并发连接数（线程数，默认 10）\n"
        "  -r N      每连接请求数（keep-alive，默认 10）\n"
        "  -u PATH   请求路径（默认 /index.html）\n"
        "  -m MARK   响应体必须包含的标记（默认 PX-BASE）\n"
        "  -t MS     单次 IO 超时（默认 10000）\n"
        "  -wait SEC 启动前等端口就绪的最长秒数（默认 0=不等）\n"
        "  -save F   把本次结果写成基线文件\n"
        "  -check F  与基线文件比（p99 <= base*tol + 20ms 且 ok 满额）\n"
        "  -tol X    比较容差倍数（默认 2.0）\n"
        "  -force    覆盖已有基线文件（记录模式用；默认「有基线就不覆盖」）\n"
        "  -sim-bad MS 【仅自测】把测量值人为抬高 MS 毫秒后再比较（证明比较真的会红）\n"
        "  -quiet    只打 RESULT/CHECK 行\n");
}

int main(int argc, char **argv) {
    const char *host = "127.0.0.1", *path = "/index.html", *marker = "PX-BASE";
    const char *savef = NULL, *checkf = NULL;
    int port = 18099, conns = 10, nreq = 10, timeout_ms = 10000, wait_s = 0, quiet = 0;
    double sim_bad_ms = 0.0;
    double tol = 2.0;
    int force = 0;

    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];
        #define NEEDARG() (i + 1 < argc ? argv[++i] : (usage(), exit(2), ""))
        if (!strcmp(a, "-p")) port = atoi(NEEDARG());
        else if (!strcmp(a, "-h")) host = NEEDARG();
        else if (!strcmp(a, "-c")) conns = atoi(NEEDARG());
        else if (!strcmp(a, "-r")) nreq = atoi(NEEDARG());
        else if (!strcmp(a, "-u")) path = NEEDARG();
        else if (!strcmp(a, "-m")) marker = NEEDARG();
        else if (!strcmp(a, "-t")) timeout_ms = atoi(NEEDARG());
        else if (!strcmp(a, "-wait")) wait_s = atoi(NEEDARG());
        else if (!strcmp(a, "-save")) savef = NEEDARG();
        else if (!strcmp(a, "-check")) checkf = NEEDARG();
        else if (!strcmp(a, "-tol")) tol = atof(NEEDARG());
        else if (!strcmp(a, "-force")) force = 1;
        else if (!strcmp(a, "-sim-bad")) sim_bad_ms = atof(NEEDARG());
        else if (!strcmp(a, "-quiet")) quiet = 1;
        else if (!strcmp(a, "-v") || !strcmp(a, "--version")) { printf("win_loadgen " LG_VER "\n"); return 0; }
        else { usage(); return 2; }
    }
    if (conns < 1 || conns > 4096 || nreq < 1 || nreq > 10000) { usage(); return 2; }

    LARGE_INTEGER f;
    QueryPerformanceFrequency(&f);
    g_freq = (double)f.QuadPart;

    WSADATA wd;
    if (WSAStartup(MAKEWORD(2, 2), &wd) != 0) { fprintf(stderr, "WSAStartup failed\n"); return 2; }

    /* 等端口就绪：连上一次立刻关掉，不计入统计 */
    if (wait_s > 0) {
        int waited = 0, up = 0;
        while (waited < wait_s * 1000) {
            SOCKET s = dial(host, port, 1000);
            if (s != INVALID_SOCKET) { closesocket(s); up = 1; break; }
            Sleep(200); waited += 200;
        }
        if (!up) { fprintf(stderr, "服务未就绪（%ds 内连不上 %s:%d）\n", wait_s, host, port); return 2; }
    }

    /* 先读基线，再跑，再写基线，最后比（顺序重要：-save/-check 可同文件） */
    double base_p99 = -1.0, base_c = 0, base_r = 0, base_ok = -1, base_p50 = -1.0, base_p90 = -1.0;
    if (checkf) {
        if (read_kv(checkf, "p99", &base_p99) == 0) {
            read_kv(checkf, "c", &base_c);
            read_kv(checkf, "r", &base_r);
            read_kv(checkf, "p50", &base_p50);
            read_kv(checkf, "p90", &base_p90);
            read_kv(checkf, "ok", &base_ok);
        } else {
            base_p99 = -1.0;   /* 没有基线 ⇒ 记录模式 */
        }
    }

    Job *jobs = (Job *)calloc((size_t)conns, sizeof(Job));
    double *lat = (double *)calloc((size_t)conns * (size_t)nreq, sizeof(double));
    HANDLE *th = (HANDLE *)calloc((size_t)conns, sizeof(HANDLE));
    if (!jobs || !lat || !th) { fprintf(stderr, "OOM\n"); return 2; }

    volatile LONG ready = 0, go = 0;
    for (int i = 0; i < conns; i++) {
        jobs[i].host = host; jobs[i].path = path; jobs[i].marker = marker;
        jobs[i].port = port; jobs[i].nreq = nreq; jobs[i].timeout_ms = timeout_ms;
        jobs[i].idx = i; jobs[i].ready = &ready; jobs[i].go = &go;
        jobs[i].lat = lat;
        th[i] = CreateThread(NULL, 0, worker, &jobs[i], 0, NULL);
        if (!th[i]) {
            fprintf(stderr, "CreateThread %d failed (err=%lu)\n", i, (unsigned long)GetLastError());
            InterlockedExchange(&go, 1);   /* 放开已在跑的线程，join 完再退（不能让它们往已释放的 lat 里写） */
            join_all(th, i);
            return 2;
        }
    }
    while (ready < conns) Sleep(1);
    double t0 = now_s();
    InterlockedExchange(&go, 1);
    int jrc = join_all(th, conns);          /* 分块等（>64 句柄）并检查返回值 */
    double wall = now_s() - t0;
    if (jrc != 0) fprintf(stderr, "join failed: err=%d threads=%d\n", jrc, conns);

    int ok = 0, bad = 0, failconn = 0;
    const char *firsterr = "";
    for (int i = 0; i < conns; i++) {
        ok += jobs[i].ok; bad += jobs[i].bad; failconn += jobs[i].failconn;
        if (jobs[i].err[0] && !firsterr[0]) firsterr = jobs[i].err;
        CloseHandle(th[i]);
    }

    /* 有效时延数组（ok 的那些） */
    double *v = (double *)malloc(sizeof(double) * (size_t)(ok > 0 ? ok : 1));
    int vn = 0;
    for (int i = 0; i < conns; i++) {
        for (int r = 0; r < jobs[i].ok && r < nreq; r++) v[vn++] = lat[(size_t)i * nreq + r];
    }
    if (vn > 0) qsort(v, (size_t)vn, sizeof(double), cmp_double);
    double p50 = 0, p90 = 0, p99 = 0, pmax = 0;
    if (vn > 0) {
        p50 = v[(int)(0.50 * (vn - 1))] * 1000.0;
        p90 = v[(int)(0.90 * (vn - 1))] * 1000.0;
        p99 = v[(int)(0.99 * (vn - 1))] * 1000.0;
        pmax = v[vn - 1] * 1000.0;
    }
    double rps = wall > 0 ? ok / wall : 0.0;

    /* 【仅自测】把测量值人为抬高后再参与比较。
     * 为什么需要它：在足够快的机器上，「把基线调小」不一定能变成红
     * （限 = base*tol+10ms，基线再小也有 10ms 地板，c=1 单次请求就只有 0.2ms）。
     * 一个永远绿的门禁本身就是缺陷，所以用「抬高实测值」证明比较算术真会开火：
     * 这台机器多快都一样红。此开关只影响比较用的三个分位数，不影响 ok/bad。 */
    if (sim_bad_ms > 0.0) {
        p50 += sim_bad_ms; p90 += sim_bad_ms; p99 += sim_bad_ms; pmax += sim_bad_ms;
        printf("SIMBAD +%.2fms (self-test only)\n", sim_bad_ms);
    }

    if (!quiet) {
        printf("win_loadgen " LG_VER "  target=%s:%d%s  c=%d r=%d (keep-alive)\n",
               host, port, path, conns, nreq);
    }
    printf("RESULT c=%d r=%d ok=%d bad=%d failconn=%d p50=%.2f p90=%.2f p99=%.2f max=%.2f rps=%.1f wall=%.3f\n",
           conns, nreq, ok, bad, failconn, p50, p90, p99, pmax, rps, wall);
    if (bad > 0 && firsterr[0]) printf("FIRSTERR %s\n", firsterr);

    /* 判据是「真的跑完了」，不是「没有 bad」：0.1.0 只看 bad>0，于是
     * 「一个请求都没发出去」（ok=0 bad=0）被当成全绿。同一个病（口径错 ⇒ 永远绿）
     * 在 W25/W32 已经治过两次，第三次出现在量具自己身上。 */
    int rc = 0;
    if (bad > 0) rc = 1;
    if (ok != conns * nreq) {
        printf("INCOMPLETE ok=%d bad=%d expected=%d\n", ok, bad, conns * nreq);
        rc = 1;
    }
    if (jrc != 0) rc = 2;

    if (savef) {
        /* 只在「还没有基线」或显式 -force 时写。
         * 为什么：比较模式下每次都覆盖基线 = 滑动基线，慢速劣化会一路被「新基线」
         *   吸收掉，永远判不出回归（W25 判据审计里同一类病：口径错了就永远绿）。 */
        FILE *probe = fopen(savef, "r");
        int exists = probe ? 1 : 0;
        if (probe) fclose(probe);
        /* 不完整的这一轮绝不能落成基线：否则「0 请求」会成为后续比较的基准，
         * 判据从此永远绿（或永远红）。要么完整，要么显式 -force。 */
        int complete = (ok == conns * nreq) && (bad == 0) && (jrc == 0);
        if ((force || !exists) && !complete) {
            printf("BASE REFUSED (incomplete ok=%d/%d bad=%d) -- use -force to accept\n",
                   ok, conns * nreq, bad);
            if (rc == 0) rc = 3;
        } else if (force || !exists) {
            FILE *fo = fopen(savef, "w");
            if (!fo) { fprintf(stderr, "写不了基线文件 %s\n", savef); rc = 2; }
            else {
                fprintf(fo, "ver=1\nc=%d\nr=%d\nok=%d\nbad=%d\nfailconn=%d\n"
                            "p50=%.2f\np90=%.2f\np99=%.2f\nmax=%.2f\nrps=%.1f\n",
                        conns, nreq, ok, bad, failconn, p50, p90, p99, pmax, rps);
                fclose(fo);
                printf("BASE saved %s\n", savef);
            }
        } else {
            printf("BASE kept %s (use -force to overwrite)\n", savef);
        }
    }

    if (checkf) {
        if (base_p99 < 0) {
            printf("CHECK c=%d NOBASE (recorded) file=%s\n", conns, checkf);
        } else if ((int)base_c != conns || (int)base_r != nreq) {
            printf("CHECK c=%d MISMATCH base(c=%d r=%d)\n", conns, (int)base_c, (int)base_r);
            rc = 3;
        } else if (base_ok >= 0 && (int)base_ok != conns * nreq) {
            /* 基线本身是「不完整的一轮」（旧版本会把 ok=0 落成基线）：
             * 拿它比必然错。必须显式报出来，不能默默 PASS 也不能默默 FAIL。 */
            printf("CHECK c=%d BASEINVALID base_ok=%d expected=%d (re-record with -record)\n",
                   conns, (int)base_ok, conns * nreq);
            rc = 3;
        } else {
            /* 三个分位数各管一摊（真机实测 W34）：
             *   p50 最稳（跟机器无关的「典型单次」）—— 紧口径，真回归逃不掉；
             *   p90 次稳 —— 紧口径；
             *   p99 在每档只有几十~上千样本时是「1/100 尾部」，受调度抳动影响极大
             *   （c=100 同一份 exe 三轮跑出 8.29 / 28.45 / 36.89），所以只拿它拦
             *   「粗尾回归」（×3 + 50ms），否则门禁会变成「随机报丧」。 */
            double l50 = base_p50 * tol + 10.0;
            double l90 = base_p90 * tol + 10.0;
            double l99 = base_p99 * 3.0 + 50.0;
            int pass = (p50 <= l50) && (p90 <= l90) && (p99 <= l99) &&
                       (bad == 0) && (ok == conns * nreq);
            printf("CHECK c=%d p50=%.2f<=%.2f p90=%.2f<=%.2f p99=%.2f<=%.2f ok=%d/%d %s\n",
                   conns, p50, l50, p90, l90, p99, l99, ok, conns * nreq, pass ? "PASS" : "FAIL");
            if (!pass) rc = 3;
        }
    }

    free(v); free(jobs); free(lat); free(th);
    WSACleanup();
    return rc;
}
