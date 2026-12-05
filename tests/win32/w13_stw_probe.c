// ============================================================
// W13 · STW 可行性探针：SuspendThread + GetThreadContext 的代价
// ------------------------------------------------------------
// 背景：POSIX 上 GC 的 stop-the-world 靠 sigaltstack + ucontext 抓线程快照；
//   Windows 两者都没有（垫片里是显式桩）。本探针只回答一个问题：
//   **「用 SuspendThread + GetThreadContext 停住 N 个线程」在 Windows 上
//   要花多少时间、拿到的 RIP 是否可信** —— 这是三档方案里最便宜那档的前提。
// 不做的事（明确留着，见 docs/WIN32_STW_DESIGN.md）：
//   · 不测「停住后主线程 malloc 会不会死锁」（那会让进程挂住，需单独的子进程+看门狗）
//   · 不测「保守扫描是否会漏根」（那要接进 runtime 的 GC）
// 编译：x86_64-w64-mingw32-gcc -O2 -o w13_stw_probe.exe w13_stw_probe.c
// ============================================================
#include <windows.h>
#include <stdio.h>

#define NW 4
#define NROUND 200

static volatile LONG g_run = 1;
static volatile LONG64 g_spin;

static DWORD WINAPI worker(LPVOID arg) {
    (void)arg;
    while (g_run) {
        g_spin++;                       /* 纯计算：让线程一直处于可被挂起的状态 */
    }
    return 0;
}

int main(void) {
    HANDLE th[NW];
    for (int i = 0; i < NW; i++) {
        th[i] = CreateThread(NULL, 0, worker, NULL, 0, NULL);
        if (!th[i]) { printf("CreateThread FAIL %d\n", i); return 2; }
    }
    Sleep(50);

    LARGE_INTEGER f, a, b, mn, mx, tot;
    QueryPerformanceFrequency(&f);
    mn.QuadPart = 0x7fffffffffffffffLL;
    mx.QuadPart = 0;
    tot.QuadPart = 0;
    int rip_ok = 0, rip_bad = 0;

    for (int r = 0; r < NROUND; r++) {
        QueryPerformanceCounter(&a);
        for (int i = 0; i < NW; i++) SuspendThread(th[i]);
        for (int i = 0; i < NW; i++) {
            CONTEXT c;
            memset(&c, 0, sizeof(c));
            c.ContextFlags = CONTEXT_CONTROL;
            if (GetThreadContext(th[i], &c) && c.Rip != 0) rip_ok++; else rip_bad++;
        }
        for (int i = 0; i < NW; i++) ResumeThread(th[i]);
        QueryPerformanceCounter(&b);

        LONGLONG d = b.QuadPart - a.QuadPart;
        tot.QuadPart += d;
        if (d < mn.QuadPart) mn.QuadPart = d;
        if (d > mx.QuadPart) mx.QuadPart = d;
    }

    double us_per_round = (double)tot.QuadPart * 1e6 / (double)f.QuadPart / (double)NROUND;
    double us_min = (double)mn.QuadPart * 1e6 / (double)f.QuadPart;
    double us_max = (double)mx.QuadPart * 1e6 / (double)f.QuadPart;

    printf("threads=%d rounds=%d\n", NW, NROUND);
    printf("stop+resume: avg=%.1fus min=%.1fus max=%.1fus (每轮含 %d 个线程)\n",
           us_per_round, us_min, us_max, NW);
    printf("per-thread: avg=%.1fus\n", us_per_round / NW);
    printf("RIP readable: ok=%d bad=%d\n", rip_ok, rip_bad);
    printf("spin counter: %d\n", (long long)g_spin > 0 ? 1 : 0);   /* 只报「动过没有」，避免抖动 */
    printf("RESULT: %s\n", (rip_bad == 0 && us_per_round < 20000) ? "PROBE-OK" : "PROBE-SLOW");

    g_run = 0;
    for (int i = 0; i < NW; i++) { ResumeThread(th[i]); WaitForSingleObject(th[i], 2000); CloseHandle(th[i]); }
    return 0;
}
