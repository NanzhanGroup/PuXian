/* ============================================================
 * tests/win32/probe/pxkill.c —— 按进程名枚举并终止（W43 负控用）
 * ------------------------------------------------------------
 * 为什么需要它（2026-12-16 实测，/data/autodrive/m519-w43-diag.md）：
 *   wine 8.0 的 `taskkill /f /im pxstorm_srv.exe` 枚举不到进程（rc=128，
 *   "Could not find process"；名字还区分大小写），`tasklist` 是空桩。
 *   同一时刻 Toolhelp32 能枚举到该进程并能 TerminateProcess 杀掉。
 *   ⇒ W43 负控（探活前杀服务）不能依赖 taskkill，改走本工具。
 *
 * 用法: pxkill.exe <进程名> [--list]
 *   进程名按大小写不敏感匹配（真机 Windows 语义）。
 *   --list  只列出当前进程（调试用），不杀。
 * 退出码: 0=至少杀掉一个（或 --list 成功） · 1=没找到 · 2=用法/环境错
 *
 * 构建: x86_64-w64-mingw32-gcc -O2 -static -o pxkill.exe pxkill.c
 * ============================================================ */
#include <windows.h>
#include <tlhelp32.h>
#include <stdio.h>
#include <string.h>

static int ci_eq(const char *a, const char *b) {
    while (*a && *b) {
        char ca = *a, cb = *b;
        if (ca >= 'A' && ca <= 'Z') ca = (char)(ca - 'A' + 'a');
        if (cb >= 'A' && cb <= 'Z') cb = (char)(cb - 'A' + 'a');
        if (ca != cb) return 0;
        a++; b++;
    }
    return *a == 0 && *b == 0;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: pxkill <process-name> [--list]\n");
        return 2;
    }
    const char *name = argv[1];
    int list = (argc > 2 && strcmp(argv[2], "--list") == 0);

    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) {
        fprintf(stderr, "pxkill: CreateToolhelp32Snapshot failed (%lu)\n",
                (unsigned long)GetLastError());
        return 2;
    }

    PROCESSENTRY32 pe;
    memset(&pe, 0, sizeof(pe));
    pe.dwSize = sizeof(pe);
    int killed = 0;
    BOOL ok = Process32First(snap, &pe);
    while (ok) {
        if (list) {
            printf("%lu\t%s\n", (unsigned long)pe.th32ProcessID, pe.szExeFile);
        } else if (ci_eq(pe.szExeFile, name)) {
            HANDLE h = OpenProcess(PROCESS_TERMINATE | SYNCHRONIZE, FALSE, pe.th32ProcessID);
            if (h != NULL) {
                if (TerminateProcess(h, 1)) {
                    /* TerminateProcess 是异步的：等它真退出再算杀成 */
                    WaitForSingleObject(h, 5000);
                    killed++;
                }
                CloseHandle(h);
            }
        }
        pe.dwSize = sizeof(pe);
        ok = Process32Next(snap, &pe);
    }
    CloseHandle(snap);

    if (list) return 0;
    if (killed > 0) {
        printf("pxkill: killed=%d name=%s\n", killed, name);
        return 0;
    }
    fprintf(stderr, "pxkill: not found: %s\n", name);
    return 1;
}
