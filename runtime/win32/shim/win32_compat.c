// ============================================================
// runtime/win32/shim/win32_compat.c —— Windows 平台垫片实现（P0）
// ------------------------------------------------------------
// 与 pxcompat.h 配对：头文件只声明 + 定义宏，实现全在这里。
// 每条实现都标注了【真实现】/【显式桩】/【部分实现】，与
// docs/PORTING_WINDOWS.md §3 的 A/B/C/D 分档对应。
//
// 原则：桩必须**响**（px_win_shim_warn 打一次 stderr），不静默降级。
// ============================================================
#define PX_WIN32_COMPAT_IMPL 1
#include "pxcompat.h"

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <sys/un.h>   /* W08：struct sockaddr_un（AF_UNIX「路径即地址」） */
#include <dirent.h>   /* W11：DIR / struct dirent（opendir 家族的宽字符实现） */
#include <wchar.h>    /* W11：wcslen / wcscpy / wcscat */
#include <bcrypt.h>   /* D1255（M530）：BCryptGenRandom（熵源） */
#include <shellapi.h> /* M531：CommandLineToArgvW（-lshell32） */

/* D1255（M530 · 缺陷 1255）：Windows 熵源【真实现】。
 * 修前 runtime.c 的 bi_os_random_hex / px_new_session_id 写死 fopen("/dev/urandom")
 * ⇒ Windows 无此路径：os_random_hex 恒 null、session id 退回 time+pid 可预测兜底。
 * BCryptGenRandom + BCRYPT_USE_SYSTEM_PREFERRED_RNG 是 CNG 的系统首选 DRBG（不依赖句柄）。 */
int px_win_entropy(void *buf, size_t n) {
    if (!buf || n == 0) return -1;
    if (n > 0x7fffffffUL) return -1;
    NTSTATUS st = BCryptGenRandom(NULL, (PUCHAR)buf, (ULONG)n,
                                  BCRYPT_USE_SYSTEM_PREFERRED_RNG);
    return (st == 0 /* STATUS_SUCCESS */) ? 0 : -1;
}

/* M531（2026-12-22 · 清歌真机报：ACP=936 时命令行中文参数乱码）：
 * Windows CRT 的 argv 来自 GetCommandLineA（CP_ACP ⇒ GBK 字节），px 内部按 UTF-8 解读。
 * 宽字符路：GetCommandLineW → CommandLineToArgvW → WideCharToMultiByte(CP_UTF8)；
 *   尾对齐 off = wargc - argc（pxvm 传 argv+ai，前 ai 条是宿主自己的参数）。
 * 宽字符路拿不到 ⇒ 回落 CP_ACP→UTF-8 逐项转。
 * 负控钩子：PX_WIN_ARGV_ANSI=1 ⇒ 强制走回落（模拟修前 ANSI 口径；门用它证判据有牙）。 */
static char *px_win_w2u8(const WCHAR *w) {
    int need = WideCharToMultiByte(CP_UTF8, 0, w, -1, NULL, 0, NULL, NULL);
    if (need <= 0) return NULL;
    char *b = (char *)malloc((size_t)need);
    if (!b) return NULL;
    if (WideCharToMultiByte(CP_UTF8, 0, w, -1, b, need, NULL, NULL) <= 0) {
        free(b);
        return NULL;
    }
    return b;
}

static char *px_win_acp2u8(const char *a) {
    int need = MultiByteToWideChar(CP_ACP, 0, a, -1, NULL, 0);
    if (need <= 0) return NULL;
    WCHAR *w = (WCHAR *)malloc((size_t)need * sizeof(WCHAR));
    if (!w) return NULL;
    if (MultiByteToWideChar(CP_ACP, 0, a, -1, w, need) <= 0) {
        free(w);
        return NULL;
    }
    char *b = px_win_w2u8(w);
    free(w);
    return b;
}

char **px_win_argv_utf8(int argc, char **argv, int *out_argc) {
    if (out_argc) *out_argc = argc;
    if (argc <= 0) return NULL;
    const char *force_ansi = getenv("PX_WIN_ARGV_ANSI");
    if (!(force_ansi && *force_ansi && force_ansi[0] != '0')) {
        LPWSTR wcmd = GetCommandLineW();
        if (wcmd) {
            int wargc = 0;
            LPWSTR *wv = CommandLineToArgvW(wcmd, &wargc);
            if (wv && wargc >= argc) {
                int off = wargc - argc, i;
                char **out = (char **)calloc((size_t)argc + 1, sizeof(char *));
                if (out) {
                    for (i = 0; i < argc; i++) {
                        out[i] = px_win_w2u8(wv[off + i]);
                        if (!out[i]) break;
                    }
                    if (i == argc) {
                        LocalFree(wv);
                        return out;
                    }
                    while (i > 0) free(out[--i]);
                    free(out);
                }
            }
            if (wv) LocalFree(wv);
        }
    }
    if (argv) {
        int i;
        char **out = (char **)calloc((size_t)argc + 1, sizeof(char *));
        if (out) {
            for (i = 0; i < argc; i++) {
                out[i] = px_win_acp2u8(argv[i] ? argv[i] : "");
                if (!out[i]) break;
            }
            if (i == argc) return out;
            while (i > 0) free(out[--i]);
            free(out);
        }
    }
    return NULL;
}

/* ============================================================
 * 0. 诊断
 * ============================================================ */
void px_win_shim_warn(const char *api, const char *why) {
    fprintf(stderr,
            "[PuXian/win32] %s 在 Windows 上不可用：%s\n"
            "              （这是平台能力缺口，不是程序缺陷；详见 docs/PORTING_WINDOWS.md §3）\n",
            api, why);
    fflush(stderr);
}

/* 静默档：这些 API 的缺失 runtime **已经显式处理**（并发 GC → 单线程回收、
 * 栈边界不可查 → 跳过线程栈扫描），属于「已知且已兜底」的能力缺口。
 * 默认不刷屏（否则每个程序启动都打一串），需要排查时设 PX_WIN_SHIM_DEBUG=1。
 * 这不是「静默降级」：降级发生在 runtime 的显式分支里，且本函数在调试档照常出声。 */
void px_win_shim_note(const char *api, const char *why) {
    const char *dbg = getenv("PX_WIN_SHIM_DEBUG");
    if (!dbg || !*dbg || strcmp(dbg, "0") == 0) return;
    fprintf(stderr, "[PuXian/win32:debug] %s：%s\n", api, why);
    fflush(stderr);
}

/* W38（IOCP 后端）：recv/read/close 的前置钩子。实现在 4b 节。
 * 返回 -2（PX_IO_UNMANAGED）表示「该 fd 未被 IOCP 管理」，调用方走原始路径。
 * 声明必须在 px_win_close/px_win_recv 之前（它们在文件前部）。 */
static int  px_io_mode_on(void);
static int  px_io_fd_recv(int fd, void *buf, size_t n, int flags);
static void px_io_fd_detach(int fd);

/* fcntl 的 O_NONBLOCK 记录表（原定义在 11 节；W38 的 IOCP recv 需要读它
 * 判「缓冲空时该阻塞还是该返回 EWOULDBLOCK」，故上移到这里） */
static unsigned char *g_nonblock = NULL;
static int g_nonblock_cap = 0;
static SRWLOCK g_nb_lk = SRWLOCK_INIT;

/* ============================================================
 * 1. winsock 初始化（幂等，构造函数跑一次）
 * ============================================================ */
static volatile LONG g_wsa_state = 0;   /* 0=未启 1=已启 */

/* ============================================================
 * 0b. 路径层（W11）：UTF-8 ↔ UTF-16 + 长路径（\\?\）
 * ------------------------------------------------------------
 * 见 pxcompat.h §1b 的设计说明。这里是**唯一**的转换点：
 *   调用点给的 UTF-8 路径 → px_win_path_w() → 绝对宽路径（超长加 \\?\\）
 *   → Win32 W 系列 API。
 * 纪律：本文件里**不再出现** A 系列（CreateFileA / GetFileAttributesExA /
 *   _wopen 之外的 ANSI CRT），新增路径调用一律走这里。
 * ============================================================ */

static int px_win_ansi_mode(void) {
    static int cached = -1;
    if (cached < 0) {
        const char *v = getenv("PX_WIN_PATH_ANSI");
        cached = (v && v[0] && strcmp(v, "0") != 0) ? 1 : 0;
    }
    return cached;
}

/* 负控 / 前提自证开关：关掉长路径前缀 ⇒ 长路径不再加 \\?\。
 * ⚠️ 实测（wine 8.0）：**wine 不强制 MAX_PATH**（它直接映射 Unix 文件系统），
 *   所以「关掉前缀 ⇒ 用例变红」在 wine 上**不成立**。这条判据只能在真机上做负控。
 *   在 wine 上改用「前提自证」：PX_WIN_PATH_DEBUG=1 打印路径层计数，
 *   正常跑 longpath_prefix ≥ 1、关掉后 = 0 ⇒ 证明这段代码真的被走到（而不是空转）。 */
static int px_win_no_longpath(void) {
    static int cached = -1;
    if (cached < 0) {
        const char *v = getenv("PX_WIN_NO_LONGPATH");
        cached = (v && v[0] && strcmp(v, "0") != 0) ? 1 : 0;
    }
    return cached;
}

/* ============================================================
 * 0b-1. 名字守门（W53）：把「Windows 静默改写名字」变成显式错误
 * ------------------------------------------------------------
 * 真机实测（W50，hongfuyuan / Win10 19045 / ACP=936）：
 *   · write_file("a.txt ") **改写的是 a.txt** —— 尾随空格被剥离，
 *     两个不同的名字指向同一个文件 ⇒ 静默覆盖、数据丢失；
 *   · write_file("x:y") 落盘是 x（0 字节）+ 数据流 y ⇒ 资源管理器、
 *     备份、sha256 看到的是个空文件，数据「看起来存在」其实隐身；
 *   · mkdir("d_sp ") → d_sp，mkdir("d_pt.") → d_pt。
 * POSIX 上这些都是**不同的名字**。守门把差异暴露在调用点（EINVAL），
 * 而不是让程序在 Windows 上悄悄改到别的文件。
 * 关闭：PX_WIN_PATH_STRICT=0（负控 / 兼容老产物），逐进程生效。
 * ============================================================ */
enum { PX_GATE_OK = 0, PX_GATE_TRAIL_SPACE, PX_GATE_TRAIL_DOT,
       PX_GATE_COLON, PX_GATE_DRIVE_REL };

static int px_win_path_strict(void) {
    static int cached = -1;
    if (cached < 0) {
        const char *v = getenv("PX_WIN_PATH_STRICT");
        cached = (v && v[0] == '0' && v[1] == 0) ? 0 : 1;
    }
    return cached;
}

/* 每个原因每进程只报一次：批量扫描里几千次失败不该刷屏 */
static void px_win_gate_report(const char *path, int why) {
    static int seen[5];
    if (why < 0 || why > 4 || seen[why]++) return;
    fprintf(stderr,
        "[PuXian/win32] 拒绝路径 \"%s\"；%s\n"
        "              名字守门（W53，POSIX 语义对齐）；临时放行：set PX_WIN_PATH_STRICT=0\n",
        path,
        why == PX_GATE_TRAIL_SPACE ? "组件以空格结尾（Windows 会静默剥掉 ⇒ 与去掉空格的名字是同一个文件）"
      : why == PX_GATE_TRAIL_DOT   ? "组件以点结尾（Windows 会静默剥掉 ⇒ 同上）"
      : why == PX_GATE_COLON       ? "组件里有 ':'（Windows 会当成 NTFS 备用数据流 ⇒ 本体 0 字节，数据隐身）"
      :                              "盘符相对路径 X:name（Windows 特有，与 X:\\name 不是一回事）");
    fflush(stderr);
}

/* 0=可接受；否则返回 PX_GATE_* */
static int px_win_name_gate(const char *path) {
    const char *p = path;
    /* \\?\ / \\.\ 前缀：内部已加，此处放行，免得把 "?" 当普通组件 */
    if (p[0] == '\\' && p[1] == '\\' && (p[2] == '?' || p[2] == '.') &&
        (p[3] == '\\' || p[3] == '/')) {
        p += 4;
        if ((p[0] == 'U' || p[0] == 'u') && (p[1] == 'N' || p[1] == 'n') &&
            (p[2] == 'C' || p[2] == 'c') && (p[3] == '\\' || p[3] == '/')) p += 4;
    }
    /* 盘符：X:\ / X:/ / X: —— ':' 唯一合法出现位置 */
    if (((p[0] >= 'A' && p[0] <= 'Z') || (p[0] >= 'a' && p[0] <= 'z')) && p[1] == ':') {
        if (p[2] == '\0' || p[2] == '/' || p[2] == '\\') p += 2;
        else return PX_GATE_DRIVE_REL;
    }
    while (*p) {
        const char *s = p;
        size_t n;
        while (*p && *p != '/' && *p != '\\') p++;
        n = (size_t)(p - s);
        /* "." / ".." 不参与判定（它们本来就是相对段） */
        if (n && !(n == 1 && s[0] == '.') && !(n == 2 && s[0] == '.' && s[1] == '.')) {
            size_t i;
            for (i = 0; i < n; i++)
                if (s[i] == ':') return PX_GATE_COLON;
            if (s[n - 1] == ' ') return PX_GATE_TRAIL_SPACE;
            if (s[n - 1] == '.') return PX_GATE_TRAIL_DOT;
        }
        if (*p) p++;
    }
    return PX_GATE_OK;
}

/* 路径层计数（单线程测试用；计数不精确到竞态，只用于自证「代码被走到」） */
static long px_path_conv_n, px_path_long_n, px_path_fallback_n;

static void px_path_report(void) {
    const char *v = getenv("PX_WIN_PATH_DEBUG");
    if (!v || !v[0] || v[0] == '0') return;
    fprintf(stderr, "[PuXian/win32] path: utf8->utf16=%ld longpath_prefix=%ld ansi_fallback=%ld\n",
            px_path_conv_n, px_path_long_n, px_path_fallback_n);
}

/* UTF-8 → UTF-16（malloc，不绝对化）。非法 UTF-8 时退 CP_ACP 并记一次 note。 */
wchar_t *px_win_u8_to_w(const char *s) {
    if (!s) { errno = EINVAL; return NULL; }
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, NULL, 0);
    UINT cp = CP_UTF8;
    if (n <= 0) {
        px_win_shim_note("path/utf8", "路径不是合法 UTF-8，按 ANSI 代码页解释");
        cp = CP_ACP;
        px_path_fallback_n++;
        n = MultiByteToWideChar(CP_ACP, 0, s, -1, NULL, 0);
    }
    if (n <= 0) { errno = EINVAL; return NULL; }
    wchar_t *w = (wchar_t *)malloc((size_t)n * sizeof(wchar_t));
    if (!w) { errno = ENOMEM; return NULL; }
    if (MultiByteToWideChar(cp, 0, s, -1, w, n) <= 0) { free(w); errno = EINVAL; return NULL; }
    return w;
}

/* UTF-16 → UTF-8（malloc） */
char *px_win_w_to_u8(const wchar_t *w) {
    if (!w) { errno = EINVAL; return NULL; }
    int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, NULL, 0, NULL, NULL);
    if (n <= 0) { errno = EINVAL; return NULL; }
    char *s = (char *)malloc((size_t)n);
    if (!s) { errno = ENOMEM; return NULL; }
    if (WideCharToMultiByte(CP_UTF8, 0, w, -1, s, n, NULL, NULL) <= 0) { free(s); errno = EINVAL; return NULL; }
    return s;
}

/* 长路径加前缀。\\server\share → \\?\UNC\server\share；其余 → \\?\... */
static wchar_t *px_win_prefix_long(const wchar_t *abs) {
    size_t L = wcslen(abs);
    wchar_t *p;
    if (wcsncmp(abs, L"\\\\?\\", 4) == 0) return _wcsdup(abs);
    if (wcsncmp(abs, L"\\\\", 2) == 0) {
        p = (wchar_t *)malloc((L + 8) * sizeof(wchar_t));
        if (!p) return NULL;
        wcscpy(p, L"\\\\?\\UNC\\");
        wcscat(p, abs + 2);
    } else {
        p = (wchar_t *)malloc((L + 5) * sizeof(wchar_t));
        if (!p) return NULL;
        wcscpy(p, L"\\\\?\\");
        wcscat(p, abs);
    }
    /* \\?\ 关闭了 Win32 的路径归一化 ⇒ '/' 会被当成字面字符，必须换成 '\' */
    for (wchar_t *q = p + 4; *q; q++) if (*q == L'/') *q = L'\\';
    return p;
}

/* UTF-8 路径 → 绝对宽路径（超长自动 \\?\）。返回值由调用方 free。 */
wchar_t *px_win_path_w(const char *path) {
    if (!path) { errno = EINVAL; return NULL; }
    /* W53：名字守门在**唯一转换点**做，一处生效于 open/fopen/stat/mkdir/rename/
     * opendir/unlink… 全部路径 API —— 不存在「漏改一处」的余地。 */
    if (px_win_path_strict()) {
        int why = px_win_name_gate(path);
        if (why != PX_GATE_OK) { px_win_gate_report(path, why); errno = EINVAL; return NULL; }
    }
    px_path_conv_n++;
    wchar_t *raw = px_win_u8_to_w(path);
    if (!raw) return NULL;
    if (px_win_ansi_mode()) return raw;          /* 负控档：保持相对 + 不加前缀 */

    DWORD need = GetFullPathNameW(raw, 0, NULL, NULL);
    wchar_t *abs = NULL;
    if (need > 0) {
        abs = (wchar_t *)malloc(((size_t)need + 1) * sizeof(wchar_t));
        if (abs && GetFullPathNameW(raw, need, abs, NULL) == 0) { free(abs); abs = NULL; }
    }
    if (!abs) {
        /* 相对路径本身已超 260：GetFullPathNameW 直接拒绝 ⇒ cwd + "\\" + raw。
         * 注意 \\?\ 不做 . / .. 归一化 —— 该路径下的相对段由调用方保证已规范；
         * 这是「超长相对路径」唯一失去的语义，已记入 WIN32_SHIM §3。 */
        wchar_t cwd[2048];
        DWORD cn = GetCurrentDirectoryW(2048, cwd);
        if (cn == 0 || cn >= 2048) { free(raw); errno = ENOENT; return NULL; }
        size_t need2 = wcslen(cwd) + 1 + wcslen(raw) + 1;
        abs = (wchar_t *)malloc(need2 * sizeof(wchar_t));
        if (!abs) { free(raw); errno = ENOMEM; return NULL; }
        wcscpy(abs, cwd);
        if (abs[0] && abs[wcslen(abs) - 1] != L'\\') wcscat(abs, L"\\");
        wcscat(abs, raw);
    }
    free(raw);
    if (wcslen(abs) < MAX_PATH - 12) return abs;
    if (px_win_no_longpath()) return abs;        /* 负控档：不加 \\?\ */
    {
        wchar_t *p = px_win_prefix_long(abs);
        free(abs);
        if (!p) { errno = ENOMEM; return NULL; }
        px_path_long_n++;
        return p;
    }
}

/* Windows 的宽路径 → .px 层可用的 UTF-8 路径：去 \\?\，斜杠统一成 '/'。
 * 为什么要统一斜杠：.px 代码里 `p + "/" + name` 是按 '/' 拼的（Linux 语义），
 *   若这里返回 '\\'，同一个 stdlib 函数在两边行为就分叉了。 */
static char *px_win_norm_back(const wchar_t *w) {
    wchar_t *tmp = _wcsdup(w);
    if (!tmp) { errno = ENOMEM; return NULL; }
    if (wcsncmp(tmp, L"\\\\?\\UNC\\", 8) == 0) {
        memmove(tmp + 2, tmp + 8, (wcslen(tmp + 8) + 1) * sizeof(wchar_t));
        tmp[0] = L'\\'; tmp[1] = L'\\';
    } else if (wcsncmp(tmp, L"\\\\?\\", 4) == 0) {
        memmove(tmp, tmp + 4, (wcslen(tmp + 4) + 1) * sizeof(wchar_t));
    }
    for (wchar_t *q = tmp; *q; q++) if (*q == L'\\') *q = L'/';
    char *s = px_win_w_to_u8(tmp);
    free(tmp);
    return s;
}

static time_t px_win_filetime_to_time(FILETIME ft) {
    ULARGE_INTEGER u;
    u.LowPart = ft.dwLowDateTime;
    u.HighPart = ft.dwHighDateTime;
    return (time_t)((u.QuadPart - 116444736000000000ULL) / 10000000ULL);
}

int px_win_mkdir(const char *path, int mode) {
    (void)mode;                                   /* Windows 无 POSIX 权限位 */
    wchar_t *w = px_win_path_w(path);
    if (!w) return -1;
    BOOL ok = CreateDirectoryW(w, NULL);
    DWORD e = ok ? 0 : GetLastError();
    free(w);
    if (ok) return 0;
    errno = (e == ERROR_ALREADY_EXISTS) ? EEXIST
          : (e == ERROR_PATH_NOT_FOUND || e == ERROR_FILE_NOT_FOUND) ? ENOENT
          : (e == ERROR_ACCESS_DENIED) ? EACCES : EIO;
    return -1;
}

/* ---- 删除：POSIX 的 unlink/rmdir 只看**父目录**写权限，不看目标本身的只读位 ----
 * W53：Windows 的 DeleteFileW / RemoveDirectoryW 对 FILE_ATTRIBUTE_READONLY 直接
 *   ACCESS_DENIED ⇒ 同一段程序在 Linux 上删得掉、在 Windows 上抛 R2001
 *   （examples/ 里有 7 处 remove() 未包 try，W49 静态发现）。
 *   这里按 POSIX 语义补一步：ACCESS_DENIED 且确实带只读位 ⇒ 清位重试一次；
 *   仍失败则**把属性还原**（不在用户文件上留副作用），再如实报错。 */
static DWORD px_win_unlink_w(wchar_t *w) {
    if (DeleteFileW(w)) return ERROR_SUCCESS;
    DWORD e = GetLastError();
    if (e != ERROR_ACCESS_DENIED) return e;
    DWORD at = GetFileAttributesW(w);
    if (at == INVALID_FILE_ATTRIBUTES || !(at & FILE_ATTRIBUTE_READONLY)) return e;
    if (!SetFileAttributesW(w, at & ~FILE_ATTRIBUTE_READONLY)) return GetLastError();
    if (DeleteFileW(w)) return ERROR_SUCCESS;
    e = GetLastError();
    SetFileAttributesW(w, at);
    return e;
}

static DWORD px_win_rmdir_w(wchar_t *w) {
    if (RemoveDirectoryW(w)) return ERROR_SUCCESS;
    DWORD e = GetLastError();
    if (e != ERROR_ACCESS_DENIED) return e;
    DWORD at = GetFileAttributesW(w);
    if (at == INVALID_FILE_ATTRIBUTES || !(at & FILE_ATTRIBUTE_READONLY)) return e;
    if (!SetFileAttributesW(w, at & ~FILE_ATTRIBUTE_READONLY)) return GetLastError();
    if (RemoveDirectoryW(w)) return ERROR_SUCCESS;
    e = GetLastError();
    SetFileAttributesW(w, at);
    return e;
}

int px_win_rmdir(const char *path) {
    wchar_t *w = px_win_path_w(path);
    if (!w) return -1;
    DWORD e = px_win_rmdir_w(w);
    free(w);
    if (e == ERROR_SUCCESS) return 0;
    errno = (e == ERROR_FILE_NOT_FOUND || e == ERROR_PATH_NOT_FOUND) ? ENOENT
          : (e == ERROR_DIR_NOT_EMPTY) ? ENOTEMPTY
          : (e == ERROR_ACCESS_DENIED) ? EACCES : EIO;
    return -1;
}

int px_win_unlink(const char *path) {
    wchar_t *w = px_win_path_w(path);
    if (!w) return -1;
    DWORD e = px_win_unlink_w(w);
    free(w);
    if (e == ERROR_SUCCESS) return 0;
    errno = (e == ERROR_FILE_NOT_FOUND || e == ERROR_PATH_NOT_FOUND) ? ENOENT
          : (e == ERROR_ACCESS_DENIED) ? EACCES : EIO;
    return -1;
}

/* remove(3)：文件优先，失败再当空目录删（与 POSIX remove 一致） */
int px_win_remove(const char *path) {
    wchar_t *w = px_win_path_w(path);
    if (!w) return -1;
    DWORD e = px_win_unlink_w(w);
    if (e == ERROR_SUCCESS) { free(w); return 0; }
    DWORD e2 = px_win_rmdir_w(w);
    free(w);
    if (e2 == ERROR_SUCCESS) return 0;
    DWORD e3 = (e == ERROR_FILE_NOT_FOUND || e == ERROR_PATH_NOT_FOUND) ? e : e2;
    errno = (e3 == ERROR_FILE_NOT_FOUND || e3 == ERROR_PATH_NOT_FOUND) ? ENOENT
          : (e3 == ERROR_DIR_NOT_EMPTY) ? ENOTEMPTY
          : (e3 == ERROR_ACCESS_DENIED) ? EACCES : EIO;
    return -1;
}

int px_win_rename(const char *from, const char *to) {
    wchar_t *a = px_win_path_w(from);
    if (!a) return -1;
    wchar_t *b = px_win_path_w(to);
    if (!b) { free(a); return -1; }
    /* MOVEFILE_REPLACE_EXISTING：对齐 rename(2) 的「目标已存在则覆盖」 */
    BOOL ok = MoveFileExW(a, b, MOVEFILE_REPLACE_EXISTING);
    DWORD e = ok ? 0 : GetLastError();
    /* W54（2026-12-04 真机）：目标带只读位时 MoveFileExW 报 ACCESS_DENIED，
     *   而 POSIX rename(2) **允许覆盖只读目标**（只读位挡的是内容修改，
     *   不挡目录项替换 —— 与 W53 修过的 unlink 同源）。
     *   做法与删除保持一致：清位重试一次；仍失败则把原属性还原回去，
     *   绝不在用户的文件上留副作用（宁可报错，也不悄悄改属性）。 */
    if (!ok && e == ERROR_ACCESS_DENIED) {
        DWORD attr = GetFileAttributesW(b);
        if (attr != INVALID_FILE_ATTRIBUTES && (attr & FILE_ATTRIBUTE_READONLY)) {
            SetFileAttributesW(b, attr & ~(DWORD)FILE_ATTRIBUTE_READONLY);
            ok = MoveFileExW(a, b, MOVEFILE_REPLACE_EXISTING);
            e = ok ? 0 : GetLastError();
            if (!ok) SetFileAttributesW(b, attr);   /* 还原 */
        }
    }
    free(a); free(b);
    if (ok) return 0;
    errno = (e == ERROR_FILE_NOT_FOUND || e == ERROR_PATH_NOT_FOUND) ? ENOENT
          : (e == ERROR_ALREADY_EXISTS) ? EEXIST
          : (e == ERROR_ACCESS_DENIED) ? EACCES : EIO;
    return -1;
}

/* stat(2) 语义：**跟随**符号链接（.px 的 file_stat 明确对齐 Go os.Stat） */
int px_win_stat(const char *path, struct stat *st) {
    if (!path || !st) { errno = EINVAL; return -1; }
    memset(st, 0, sizeof(*st));
    wchar_t *w = px_win_path_w(path);
    if (!w) return -1;
    HANDLE h = CreateFileW(w, FILE_READ_ATTRIBUTES,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, NULL);
    if (h == INVALID_HANDLE_VALUE) {
        DWORD e = GetLastError();
        /* W32（2026-12-01 真机）：AF_UNIX 端点**打不开**。
         *   Windows 的 unix 套接字文件名在目录里是一个 reparse point
         *   （Attributes = Archive|ReparsePoint），CreateFileW 直接
         *   ERROR_CANT_ACCESS_FILE / "The file cannot be accessed by the system"。
         *   POSIX 下 stat("x.sock") 是**成功**的（S_IFSOCK），而 .px 侧
         *   `file_stat(p) != null` 正是「套接字已就绪」的判据 ⇒ 这里必须
         *   退一步用「只读属性、不打开句柄」的 GetFileAttributesExW。
         *   实测症状：AF_UNIX 服务端 bind 成功、socket 文件已出现，但
         *   wait_sock() 永远等不到（w08 用例第 0 条判据直接红）。 */
        WIN32_FILE_ATTRIBUTE_DATA fx;
        if (GetFileAttributesExW(w, GetFileExInfoStandard, &fx)) {
            free(w);
            DWORD attr = fx.dwFileAttributes;
            if (attr & FILE_ATTRIBUTE_DIRECTORY) {
                st->st_mode = _S_IFDIR | 0755;
            } else if (attr & FILE_ATTRIBUTE_REPARSE_POINT) {
                /* 打不开的 reparse point：在本移植里只有 AF_UNIX 端点会走到这里。
                 *   报 S_IFSOCK 与 Linux 一致（is_file/is_dir 都为假）。 */
                st->st_mode = _S_IFSOCK | 0644;
            } else {
                st->st_mode = _S_IFREG | 0644;
            }
            st->st_size = (long long)(((ULONGLONG)fx.nFileSizeHigh << 32) | fx.nFileSizeLow);
            st->st_mtime = px_win_filetime_to_time(fx.ftLastWriteTime);
            st->st_atime = px_win_filetime_to_time(fx.ftLastAccessTime);
            st->st_ctime = px_win_filetime_to_time(fx.ftCreationTime);
            st->st_nlink = 1;
            return 0;
        }
        free(w);
        errno = (e == ERROR_FILE_NOT_FOUND || e == ERROR_PATH_NOT_FOUND) ? ENOENT
              : (e == ERROR_ACCESS_DENIED) ? EACCES : EIO;
        return -1;
    }
    free(w);
    BY_HANDLE_FILE_INFORMATION bi;
    if (!GetFileInformationByHandle(h, &bi)) { CloseHandle(h); errno = EIO; return -1; }
    CloseHandle(h);
    st->st_mode = (bi.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ? (_S_IFDIR | 0755)
                                                                  : (_S_IFREG | 0644);
    st->st_size = (long long)(((ULONGLONG)bi.nFileSizeHigh << 32) | bi.nFileSizeLow);
    st->st_mtime = px_win_filetime_to_time(bi.ftLastWriteTime);
    st->st_atime = px_win_filetime_to_time(bi.ftLastAccessTime);
    st->st_ctime = px_win_filetime_to_time(bi.ftCreationTime);
    st->st_nlink = (unsigned short)bi.nNumberOfLinks;
    return 0;
}

int px_win_chmod(const char *path, int mode) {
    wchar_t *w = px_win_path_w(path);
    if (!w) return -1;
    int r = _wchmod(w, mode);
    free(w);
    return r;
}

int px_win_truncate(const char *path, long long len) {
    wchar_t *w = px_win_path_w(path);
    if (!w) return -1;
    HANDLE h = CreateFileW(w, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                           NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    free(w);
    if (h == INVALID_HANDLE_VALUE) { errno = ENOENT; return -1; }
    LARGE_INTEGER li;
    li.QuadPart = (LONGLONG)len;
    BOOL ok = SetFilePointerEx(h, li, NULL, FILE_BEGIN) && SetEndOfFile(h);
    CloseHandle(h);
    if (!ok) { errno = EIO; return -1; }
    return 0;
}

int px_win_access(const char *path, int mode) {
    wchar_t *w = px_win_path_w(path);
    if (!w) return -1;
    int r = _waccess(w, mode);
    free(w);
    return r;
}

char *px_win_getcwd(char *buf, size_t n) {
    if (!buf || n == 0) { errno = EINVAL; return NULL; }
    wchar_t wbuf[4096];
    if (!_wgetcwd(wbuf, 4096)) return NULL;
    char *u8 = px_win_norm_back(wbuf);
    if (!u8) return NULL;
    if (strlen(u8) + 1 > n) { free(u8); errno = ERANGE; return NULL; }
    strcpy(buf, u8);
    free(u8);
    return buf;
}

int px_win_chdir(const char *path) {
    wchar_t *w = px_win_path_w(path);
    if (!w) return -1;
    int r = _wchdir(w);
    free(w);
    return r;
}

/* ---- 目录遍历：_wopendir/_wreaddir（宽字符）+ UTF-8 回填 ----
 * DIR* 里装的是 mingw 的 _WDIR*，我们对 runtime 只当不透明指针用；
 * readdir 每次都把宽文件名转成 UTF-8 填进自己的 struct dirent。 */
DIR *px_win_opendir(const char *path) {
    wchar_t *w = px_win_path_w(path);
    if (!w) return NULL;
    _WDIR *d = _wopendir(w);
    free(w);
    if (!d) {
        errno = (errno == ENOENT) ? ENOENT : EIO;
        return NULL;
    }
    return (DIR *)d;
}

static __thread struct dirent px_win_de;

struct dirent *px_win_readdir(DIR *d) {
    if (!d) { errno = EINVAL; return NULL; }
    struct _wdirent *we = _wreaddir((_WDIR *)d);
    if (!we) return NULL;
    char *u8 = px_win_w_to_u8(we->d_name);
    if (!u8) return NULL;
    memset(&px_win_de, 0, sizeof(px_win_de));
    strncpy(px_win_de.d_name, u8, sizeof(px_win_de.d_name) - 1);
    px_win_de.d_namlen = (unsigned short)strlen(px_win_de.d_name);
    free(u8);
    return &px_win_de;
}

int px_win_closedir(DIR *d) {
    if (!d) { errno = EINVAL; return -1; }
    return _wclosedir((_WDIR *)d);
}

void px_win_rewinddir(DIR *d) {
    if (d) _wrewinddir((_WDIR *)d);
}

int px_win_wsa_startup(void) {
    if (g_wsa_state == 1) return 0;
    if (InterlockedCompareExchange(&g_wsa_state, 2, 0) == 0) {
        WSADATA w;
        if (WSAStartup(MAKEWORD(2, 2), &w) != 0) {
            g_wsa_state = 3;            /* 失败标记 */
            return -1;
        }
        g_wsa_state = 1;
        return 0;
    }
    /* 别的线程正在起：等它落定 */
    while (g_wsa_state == 2) Sleep(0);
    return g_wsa_state == 1 ? 0 : -1;
}

/* D1237（M525）：控制台输出代码页 —— 默认 CP936 下 pxc/pxi 的 UTF-8 中文全乱码。
 *   只在「真连着控制台」（stdout/stderr 任一为 tty）时改 65001；退出用 atexit
 *   还原原 CP（控制台是共享资源，不把用户窗口留在 65001）。
 *   重定向 / 管道不改：非 tty 已 _O_BINARY，消费者（PowerShell/脚本）自己解 UTF-8。 */
static UINT g_px_orig_console_cp = 0;
static void px_win_console_cp_restore(void) {
    if (g_px_orig_console_cp != 0) {
        (void)SetConsoleOutputCP(g_px_orig_console_cp);
        g_px_orig_console_cp = 0;
    }
}

__attribute__((constructor)) static void px_win_ctor(void) {
    /* W10：标准流模式 —— 「重定向即二进制」，与 Linux 的字节精确语义对齐。
     *   症状（未修时）：`read(0, n)` 在管道/文件下走文本模式，CRT 把 `\r\n` 翻成 `\n`
     *   ⇒ LSP 的 `Content-Length: …\r\n\r\n` 定界符被吃掉（实测 97 字节输入读成 95 字节、
     *   `bytes_find(buf, "\r\n\r\n")` 返回 null ⇒ pxlsp 在 Windows 上**零输出退出**）。
     *   取舍：真控制台仍保留文本模式（否则 Win32 控制台「阶梯错行」）；
     *   重定向到管道/文件时一律二进制（与 Linux 逐字节一致，协议/二进制安全）。 */
    if (!_isatty(0)) _setmode(0, _O_BINARY);
    if (!_isatty(1)) _setmode(1, _O_BINARY);
    if (!_isatty(2)) _setmode(2, _O_BINARY);
    /* D1237（M525）：tty 时把控制台输出代码页切 UTF-8，退出还原（见上方注释） */
    if (_isatty(1) || _isatty(2)) {
        UINT cp = GetConsoleOutputCP();
        if (cp != 0 && cp != 65001) {
            g_px_orig_console_cp = cp;
            SetConsoleOutputCP(65001);
            atexit(px_win_console_cp_restore);
        }
    }
    px_win_wsa_startup();
    /* W11：路径层计数在退出时打印（PX_WIN_PATH_DEBUG=1 才打）—— 前提自证用：
     * 证明「>260 路径」确实走了 \\?\ 前缀分支，而不是靠 wine 的宽容侥幸通过。 */
    atexit(px_path_report);
}

/* W08：mingw 的 errno.h 在部分版本里没有这几个 POSIX 名字 —— 补兜底值，
 * 保证 px_wsa_to_errno 的映射表在任何 mingw 上都能编过。 */
#ifndef EAFNOSUPPORT
#define EAFNOSUPPORT 102
#endif
#ifndef ENOTCONN
#define ENOTCONN 107
#endif
#ifndef EOPNOTSUPP
#define EOPNOTSUPP 129
#endif
#ifndef ENOPROTOOPT
#define ENOPROTOOPT 109
#endif

/* WSA 错误 → errno。runtime 的 `errno == EAGAIN` 判断依赖这一步。 */
static int px_wsa_to_errno(int e) {
    switch (e) {
    case 0:                 return 0;
    case WSAEWOULDBLOCK:    return EAGAIN;      /* mingw: EWOULDBLOCK=140 ≠ EAGAIN=11 */
    case WSAEINPROGRESS:    return EINPROGRESS;
    case WSAEALREADY:       return EALREADY;
    case WSAEINTR:          return EINTR;
    case WSAECONNRESET:     return ECONNRESET;
    case WSAECONNABORTED:   return ECONNABORTED;
    case WSAECONNREFUSED:   return ECONNREFUSED;
    case WSAETIMEDOUT:      return ETIMEDOUT;
    case WSAENETUNREACH:    return ENETUNREACH;
    case WSAEHOSTUNREACH:   return EHOSTUNREACH;
    case WSAENETDOWN:       return ENETDOWN;
    case WSAENETRESET:      return ENETRESET;
    case WSAEADDRINUSE:     return EADDRINUSE;
    case WSAEADDRNOTAVAIL:  return EADDRNOTAVAIL;
    case WSAENOTSOCK:       return ENOTSOCK;
    case WSAEINVAL:         return EINVAL;
    case WSAEMFILE:         return EMFILE;
    case WSAENOBUFS:        return ENOBUFS;
    case WSAEBADF:          return EBADF;
    case WSAEACCES:         return EACCES;
    case WSAEFAULT:         return EFAULT;
    case WSAESHUTDOWN:      return EPIPE;
    case WSAEAFNOSUPPORT:   return EAFNOSUPPORT;   /* W08：AF_UNIX 不可用（wine/老系统） */
    case WSAENOTCONN:       return ENOTCONN;
    case WSAEOPNOTSUPP:     return EOPNOTSUPP;
    case WSAENOPROTOOPT:    return ENOPROTOOPT;
    case WSASYSNOTREADY:    return ENOSYS;
    case WSANOTINITIALISED: return ENOSYS;
    default:                return EIO;
    }
}

/* ---- 套接字句柄登记表：close() 要能区分 socket 与文件 ----
 * W18 修正：原来是 `g_sock_used[PX_MAX_SOCK=4096]` 按 **SOCKET 值** 直接索引。
 *   wine 8.0 的 SOCKET 是步长 8 的真句柄（实测 srv[0]=64, srv[503]=4088,
 *   srv[504]=4096, srv[599]=4856），于是第 505 个套接字起值 ≥ 4096 →
 *   「不登记」→ px_is_sock() 恒 0 → 该套接字被当成文件：
 *     · epoll_ctl 把它当管道（走 PeekNamedPipe，返回 EPOLLERR|EPOLLHUP）；
 *     · close() 走 _close() 而不是 closesocket()（fd 泄漏 + 端口不释放）；
 *     · send/recv 直接 ENOTSOCK。
 *   即「并发一过 ~500 条连接，后一半连接静默变哑」，正是 W15/W17 高并发
 *   不绿的真根因（与 epoll 的 fd 容量无关，见 docs/W18_EP_SCALE.md）。
 * 现在：开放寻址哈希集合（int 键，键 = SOCKET 值），按需翻倍扩容，
 *   SRWLOCK 保护；不再有「值域上限」。
 * 负控：PX_SOCK_LEGACY=1 还原旧行为（值 ≥ PX_MAX_SOCK 不登记）⇒ W18 用例必须红。
 */
#define PX_MAX_SOCK     4096       /* 仅负控用：旧实现的值域上限 */
#define PX_SOCK_MIN_CAP 512

typedef struct {
    int *key;      /* 存 fd+1，0 = 空槽 */
    int cap;
    int n;
} px_sock_set;

static px_sock_set g_sock_set;
static SRWLOCK g_sock_lk = SRWLOCK_INIT;
static volatile LONG g_sock_legacy = -1;

static int px_sock_legacy(void) {
    LONG v = g_sock_legacy;
    if (v >= 0) return (int)v;
    int d = (getenv("PX_SOCK_LEGACY") && atoi(getenv("PX_SOCK_LEGACY")) > 0) ? 1 : 0;
    if (InterlockedCompareExchange(&g_sock_legacy, d, -1) != -1) return (int)g_sock_legacy;
    return d;
}

static unsigned px_sock_hash(int v) {
    unsigned h = (unsigned)v;
    h ^= h >> 16; h *= 0x7feb352dU;
    h ^= h >> 15; h *= 0x846ca68bU;
    h ^= h >> 16;
    return h;
}

/* 容量为 2 的幂；纯插入时在锁内调用 */
static int px_sock_set_put(int v) {
    if (!g_sock_set.cap) {
        g_sock_set.cap = PX_SOCK_MIN_CAP;
        g_sock_set.key = (int *)calloc((size_t)g_sock_set.cap, sizeof(int));
        if (!g_sock_set.key) { g_sock_set.cap = 0; return -1; }
    } else if ((g_sock_set.n + 1) * 2 >= g_sock_set.cap) {
        int ncap = g_sock_set.cap * 2;
        int *nk = (int *)calloc((size_t)ncap, sizeof(int));
        if (!nk) return -1;
        for (int i = 0; i < g_sock_set.cap; i++) {
            if (!g_sock_set.key[i]) continue;
            unsigned h = px_sock_hash(g_sock_set.key[i] - 1) & (unsigned)(ncap - 1);
            while (nk[h]) h = (h + 1) & (unsigned)(ncap - 1);
            nk[h] = g_sock_set.key[i];
        }
        free(g_sock_set.key);
        g_sock_set.key = nk;
        g_sock_set.cap = ncap;
    }
    unsigned mask = (unsigned)(g_sock_set.cap - 1);
    unsigned h = px_sock_hash(v) & mask;
    for (;;) {
        int k = g_sock_set.key[h];
        if (k == v + 1) return 0;              /* 已存在 */
        if (k == 0) { g_sock_set.key[h] = v + 1; g_sock_set.n++; return 0; }
        h = (h + 1) & mask;
    }
}

static int px_sock_set_has(int v) {
    if (!g_sock_set.cap || !g_sock_set.key) return 0;
    unsigned mask = (unsigned)(g_sock_set.cap - 1);
    unsigned h = px_sock_hash(v) & mask;
    for (unsigned i = 0; i <= mask; i++) {
        int k = g_sock_set.key[h];
        if (k == 0) return 0;
        if (k == v + 1) return 1;
        h = (h + 1) & mask;
    }
    return 0;
}

/* 删除：开放寻址的「回填后搬移」实现，避免墓碑累积 */
static int px_sock_set_del(int v) {
    if (!g_sock_set.cap || !g_sock_set.key) return 0;
    unsigned mask = (unsigned)(g_sock_set.cap - 1);
    unsigned h = px_sock_hash(v) & mask;
    unsigned hole = 0; int found = 0;
    for (unsigned i = 0; i <= mask; i++) {
        int k = g_sock_set.key[h];
        if (k == 0) break;
        if (k == v + 1) { hole = h; found = 1; break; }
        h = (h + 1) & mask;
    }
    if (!found) return 0;
    /* 向后搬移同一簇里「允许落在空洞位置」的键，直到遇到空槽 */
    g_sock_set.key[hole] = 0;
    unsigned j = (hole + 1) & mask;
    while (g_sock_set.key[j]) {
        unsigned home = px_sock_hash(g_sock_set.key[j] - 1) & mask;
        /* 判断 home 是否在 (hole, j] 的循环区间内；是则可搬到 hole */
        int movable = (hole <= j) ? (home <= hole || home > j)
                                  : (home <= hole && home > j);
        if (movable) {
            g_sock_set.key[hole] = g_sock_set.key[j];
            g_sock_set.key[j] = 0;
            hole = j;
        }
        j = (j + 1) & mask;
    }
    g_sock_set.n--;
    return 1;
}

static int px_sock_register(SOCKET s) {
    int v = (int)(INT_PTR)s;                 /* 句柄有效值恒在 32 位内 */
    if (v < 0) return v;
    if (px_sock_legacy() && v >= PX_MAX_SOCK) return v;   /* 负控：旧行为 */
    AcquireSRWLockExclusive(&g_sock_lk);
    px_sock_set_put(v);
    ReleaseSRWLockExclusive(&g_sock_lk);
    return v;
}
static int px_sock_unregister(int fd) {
    if (fd < 0) return -1;
    if (px_sock_legacy() && fd >= PX_MAX_SOCK) return -1;
    AcquireSRWLockExclusive(&g_sock_lk);
    int r = px_sock_set_del(fd);
    ReleaseSRWLockExclusive(&g_sock_lk);
    return r;
}
static int px_is_sock(int fd) {
    if (fd < 0) return 0;
    AcquireSRWLockShared(&g_sock_lk);
    int r = px_sock_set_has(fd);
    ReleaseSRWLockShared(&g_sock_lk);
    return r;
}

/* ============================================================
 * 1b. AF_UNIX（W08）—— 原生优先，缺失时「回环 + 端口文件」
 * ------------------------------------------------------------
 * 已证实的事实：
 *   · Windows 10 1803+ 的 winsock **原生支持** AF_UNIX（SOCKADDR_UN）；
 *   · wine 8.0 / Win7 / Win8 / Server 2012 **不支持** ——
 *     socket(AF_UNIX, SOCK_STREAM, 0) 直接 WSAEAFNOSUPPORT(10047)
 *     （本机 wine 8.0 实测：10047，见 tests/win32/w08_afunix.px 的日志）。
 * 于是两档：
 *   原生档：路径绝对化后直接交给 winsock；
 *   降级档：底层换成 AF_INET 回环 —— bind() 时把实际端口写进 path
 *           指向的「端口文件」，connect() 时从该文件读端口。对外
 *           语义仍是「文件路径即地址」，**runtime 一行不用改**。
 * 端口文件（纯文本，可直接 cat）：
 *   #PUXI-UNIX-EMU 1 <stream|dgram> <port> <pid>
 * 强制档：PX_WIN_UNIX=auto(默认) | native | emu
 *   `native` 在 wine 上会**响亮失败**（不是静默降级），用来确认
 *   「降级档确实是被迫走的，而不是把原生档写坏了」。
 * ============================================================ */
#define PX_UNIX_TAB     256
#define PX_UNIX_PATHBUF 512

typedef struct {
    int  fdkey;          /* 0 = 空槽；否则 fd+1 */
    int  emu;            /* 1 = 降级档（底层是 AF_INET） */
    int  dgram;          /* 1 = SOCK_DGRAM */
    char path[108];      /* 绑定的 socket 路径（绝对化后） */
} PxUnixSlot;

static PxUnixSlot g_unix_tab[PX_UNIX_TAB];
static SRWLOCK    g_unix_lk = SRWLOCK_INIT;
static int        g_unix_native = -1;   /* -1 未探测 / 0 不支持 / 1 支持 */

static unsigned px_unix_hash(int fd) { return (unsigned)(fd * 2654435761u) % PX_UNIX_TAB; }

static PxUnixSlot *px_unix_slot_get(int fd) {
    if (fd < 0) return NULL;
    PxUnixSlot *r = NULL;
    AcquireSRWLockShared(&g_unix_lk);
    unsigned h = px_unix_hash(fd);
    for (unsigned i = 0; i < PX_UNIX_TAB; i++) {
        PxUnixSlot *s = &g_unix_tab[(h + i) % PX_UNIX_TAB];
        if (s->fdkey == 0) break;
        if (s->fdkey == fd + 1) { r = s; break; }
    }
    ReleaseSRWLockShared(&g_unix_lk);
    return r;
}
static PxUnixSlot *px_unix_slot_alloc(int fd, int emu, int dgram) {
    if (fd < 0) return NULL;
    PxUnixSlot *r = NULL;
    AcquireSRWLockExclusive(&g_unix_lk);
    unsigned h = px_unix_hash(fd);
    for (unsigned i = 0; i < PX_UNIX_TAB; i++) {
        PxUnixSlot *s = &g_unix_tab[(h + i) % PX_UNIX_TAB];
        if (s->fdkey == fd + 1) { r = s; break; }
        if (s->fdkey == 0) { memset(s, 0, sizeof *s); s->fdkey = fd + 1; r = s; break; }
    }
    if (r) { r->emu = emu; r->dgram = dgram; }
    ReleaseSRWLockExclusive(&g_unix_lk);
    return r;
}
static void px_unix_slot_free(int fd) {
    PxUnixSlot *s = px_unix_slot_get(fd);
    if (!s) return;
    AcquireSRWLockExclusive(&g_unix_lk);
    s->fdkey = 0; s->emu = 0; s->dgram = 0; s->path[0] = '\0';
    ReleaseSRWLockExclusive(&g_unix_lk);
}
static void px_unix_slot_setpath(int fd, const char *path) {
    PxUnixSlot *s = px_unix_slot_get(fd);
    if (!s) s = px_unix_slot_alloc(fd, 1, 0);
    if (!s) return;
    AcquireSRWLockExclusive(&g_unix_lk);
    snprintf(s->path, sizeof s->path, "%s", path);
    ReleaseSRWLockExclusive(&g_unix_lk);
}

/* 原生 AF_UNIX 是否可用（一次探测；PX_WIN_UNIX 可强制） */
static int px_unix_native_ok(void) {
    if (g_unix_native >= 0) return g_unix_native;
    const char *force = getenv("PX_WIN_UNIX");
    if (force && strcmp(force, "emu") == 0) { g_unix_native = 0; return 0; }
    if (force && strcmp(force, "native") == 0) { g_unix_native = 1; return 1; }
    if (px_win_wsa_startup() != 0) { g_unix_native = 0; return 0; }
    SOCKET probe = socket(AF_UNIX, SOCK_STREAM, 0);
    if (probe == INVALID_SOCKET) {
        g_unix_native = 0;
        px_win_shim_note("AF_UNIX(原生)",
            "本机 winsock 不支持 AF_UNIX（需 Win10 1803+；wine/Win7/Win8 均无）→ 自动降级为「回环 + 端口文件」，对外语义不变");
    } else {
        closesocket(probe);
        g_unix_native = 1;
        px_win_shim_note("AF_UNIX(原生)", "winsock 原生支持，走 SOCKADDR_UN");
    }
    return g_unix_native;
}

/* 从 sockaddr_un 取路径并绝对化（相对路径按**当前工作目录**解析，
 * 与 Linux 语义一致；两个进程若 CWD 不同，相对路径本来就不同 —— 不是差异）。 */
static int px_unix_resolve(const struct sockaddr *a, int len, char *out, size_t cap) {
    (void)len;
    if (!a) { errno = EINVAL; return -1; }
    const struct sockaddr_un *ua = (const struct sockaddr_un *)a;
    if (ua->sun_path[0] == '\0') {
        /* Linux 抽象命名空间（首字节 NUL）：Windows 无对应物，**不许静默** */
        px_win_shim_warn("AF_UNIX 抽象命名空间",
                         "Windows 无抽象命名空间（@name），请改用文件路径");
        errno = EAFNOSUPPORT;
        return -1;
    }
    char abs[PX_UNIX_PATHBUF];
    if (_fullpath(abs, ua->sun_path, (int)sizeof abs) == NULL) {
        snprintf(abs, sizeof abs, "%s", ua->sun_path);
    }
    if (strlen(abs) >= cap) { errno = ENAMETOOLONG; return -1; }
    snprintf(out, cap, "%s", abs);
    return 0;
}

/* 降级档：bind 到回环 + 写端口文件 */
static int px_unix_emu_bind(int fd, const char *path, int dgram) {
    struct sockaddr_in sa;
    memset(&sa, 0, sizeof sa);
    sa.sin_family = AF_INET;
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    sa.sin_port = 0;
    if (bind((SOCKET)(INT_PTR)fd, (struct sockaddr *)&sa, sizeof sa) != 0) {
        errno = px_wsa_to_errno(WSAGetLastError());
        return -1;
    }
    int l = (int)sizeof sa;
    if (getsockname((SOCKET)(INT_PTR)fd, (struct sockaddr *)&sa, &l) != 0) {
        errno = px_wsa_to_errno(WSAGetLastError());
        return -1;
    }
    int port = ntohs(sa.sin_port);
    FILE *f = fopen(path, "wb");   /* 二进制：避免 CRT 文本模式改写 */
    if (!f) return -1;             /* errno 已由 fopen 置位 */
    fprintf(f, "#PUXI-UNIX-EMU 1 %s %d %d\n",
            dgram ? "dgram" : "stream", port, (int)GetCurrentProcessId());
    fclose(f);
    return 0;
}

/* 降级档：从端口文件取目标端口 */
static int px_unix_emu_target(const char *path, int *port, int *dgram) {
    FILE *f = fopen(path, "rb");
    if (!f) { errno = ENOENT; return -1; }        /* 与 Linux connect 不存在的 *.sock 一致 */
    char line[160], proto[16];
    int p = 0, pid = 0, got = 0;
    if (fgets(line, (int)sizeof line, f)) {
        if (sscanf(line, "#PUXI-UNIX-EMU %*d %15s %d %d", proto, &p, &pid) == 3 &&
            p > 0 && p < 65536) got = 1;
    }
    fclose(f);
    if (!got) { errno = ECONNREFUSED; return -1; } /* 不是端口文件：响亮失败，不猜 */
    *port = p;
    *dgram = (strcmp(proto, "dgram") == 0);
    return 0;
}

/* 降级档：把「路径」伪装回 sockaddr_un 交给调用方（runtime 靠
 * ss_family == AF_UNIX 判断「这是 unix 连接」，原生档/降级档必须一致） */
static int px_unix_fill_addr(struct sockaddr *a, int *len, const char *path) {
    if (!a || !len) return 0;
    if (*len < (int)sizeof(struct sockaddr_un)) { *len = (int)sizeof(struct sockaddr_un); return 0; }
    struct sockaddr_un ua;
    memset(&ua, 0, sizeof ua);
    ua.sun_family = AF_UNIX;
    snprintf(ua.sun_path, sizeof ua.sun_path, "%s", path);
    memcpy(a, &ua, sizeof ua);
    *len = (int)sizeof ua;
    return 0;
}

/* ============================================================
 * 2. 套接字入口（【真实现】winsock + errno 映射）
 * ============================================================ */
int px_win_socket(int domain, int type, int proto) {
    if (px_win_wsa_startup() != 0) { errno = ENOSYS; return -1; }
    /* W08：AF_UNIX —— 原生不可用（wine / Win7 / Win8）时降级为 AF_INET 回环 */
    int is_unix = (domain == AF_UNIX);
    if (is_unix && !px_unix_native_ok()) {
        int t = (type == SOCK_DGRAM) ? SOCK_DGRAM : SOCK_STREAM;
        SOCKET s2 = socket(AF_INET, t, 0);
        if (s2 == INVALID_SOCKET) { errno = px_wsa_to_errno(WSAGetLastError()); return -1; }
        int f2 = px_sock_register(s2);
        px_unix_slot_alloc(f2, 1, t == SOCK_DGRAM);
        return f2;
    }
    SOCKET s = socket(domain, type, proto);
    if (s == INVALID_SOCKET) { errno = px_wsa_to_errno(WSAGetLastError()); return -1; }
    int fd = px_sock_register(s);
    if (is_unix) px_unix_slot_alloc(fd, 0, type == SOCK_DGRAM);  /* 原生档也留槽：getsockname 要回 sockaddr_un */
    return fd;
}

int px_win_close(int fd) {
    if (px_is_sock(fd)) {
        px_unix_slot_free(fd);     /* W08：AF_UNIX 槽位随 fd 一起回收 */
        /* W38：必须先 CancelIoEx 再关句柄 —— 否则未完成的 WSARecv 会在 fd 被
         * 复用后把完成包投到新连接上（串包，IOCP_DESIGN §5 风险 2）。 */
        if (px_io_mode_on()) px_io_fd_detach(fd);
        px_sock_unregister(fd);
        if (closesocket((SOCKET)(INT_PTR)fd) != 0) {
            errno = px_wsa_to_errno(WSAGetLastError());
            return -1;
        }
        return 0;
    }
    return _close(fd);
}

#define PX_SOCK_CALL2(name, fn, args...)                        \
    do {                                                        \
        if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }    \
        int rc = fn((SOCKET)(INT_PTR)fd, ##args);                \
        if (rc < 0) { errno = px_wsa_to_errno(WSAGetLastError()); } \
        return rc;                                              \
    } while (0)

int px_win_bind(int fd, const struct sockaddr *a, int len) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
    /* W08：AF_UNIX —— 降级档写端口文件；原生档路径绝对化后交给 winsock */
    PxUnixSlot *sl = px_unix_slot_get(fd);
    if (sl) {
        char path[PX_UNIX_PATHBUF];
        if (px_unix_resolve(a, len, path, sizeof path) != 0) return -1;
        if (sl->emu) {
            if (px_unix_emu_bind(fd, path, sl->dgram) != 0) return -1;
        } else {
            struct sockaddr_un ua;
            memset(&ua, 0, sizeof ua);
            ua.sun_family = AF_UNIX;
            snprintf(ua.sun_path, sizeof ua.sun_path, "%s", path);
            if (bind((SOCKET)(INT_PTR)fd, (struct sockaddr *)&ua, (int)sizeof ua) != 0) {
                errno = px_wsa_to_errno(WSAGetLastError());
                return -1;
            }
        }
        px_unix_slot_setpath(fd, path);
        return 0;
    }
    int rc = bind((SOCKET)(INT_PTR)fd, a, len);
    if (rc != 0) errno = px_wsa_to_errno(WSAGetLastError());
    return rc;
}
int px_win_listen(int fd, int backlog) {
    PX_SOCK_CALL2(listen, listen, backlog);
}
int px_win_connect(int fd, const struct sockaddr *a, int len) {
    /* W08：AF_UNIX —— 降级档从端口文件取端口，原生档路径绝对化 */
    PxUnixSlot *sl = px_unix_slot_get(fd);
    if (sl) {
        char path[PX_UNIX_PATHBUF];
        if (px_unix_resolve(a, len, path, sizeof path) != 0) return -1;
        int rc2;
        if (sl->emu) {
            int port = 0, dg = 0;
            if (px_unix_emu_target(path, &port, &dg) != 0) return -1;
            struct sockaddr_in sa;
            memset(&sa, 0, sizeof sa);
            sa.sin_family = AF_INET;
            sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
            sa.sin_port = htons((unsigned short)port);
            rc2 = connect((SOCKET)(INT_PTR)fd, (struct sockaddr *)&sa, (int)sizeof sa);
        } else {
            /* W32（2026-12-01 真机）：路径不存在 ⇒ ENOENT，必须与降级档一致。
             *   降级档读端口文件，路径缺失天然给 ENOENT；原生档直接交给 winsock，
             *   实测真机返回 WSAECONNREFUSED ⇒ errno=ECONNREFUSED(107)，而 POSIX
             *   connect() 对「路径不存在」给 ENOENT(2)。判据是「Linux 与 Windows
             *   逐字节一致」⇒ 这里先做一次存在性检查，把两档口径对齐。
             *   注意只查「存不存在」，不查「是不是套接字」：存在但没人在听
             *   仍应得到 ECONNREFUSED（与 Linux 语义一致）。 */
            wchar_t *wp = px_win_path_w(path);
            if (!wp) return -1;
            DWORD attrs = GetFileAttributesW(wp);
            free(wp);
            if (attrs == INVALID_FILE_ATTRIBUTES) { errno = ENOENT; return -1; }

            struct sockaddr_un ua;
            memset(&ua, 0, sizeof ua);
            ua.sun_family = AF_UNIX;
            snprintf(ua.sun_path, sizeof ua.sun_path, "%s", path);
            rc2 = connect((SOCKET)(INT_PTR)fd, (struct sockaddr *)&ua, (int)sizeof ua);
        }
        if (rc2 != 0) {
            int e2 = WSAGetLastError();
            if (e2 == WSAEWOULDBLOCK || e2 == WSAEINPROGRESS) { errno = EINPROGRESS; return -1; }
            errno = px_wsa_to_errno(e2);
            return -1;
        }
        px_unix_slot_setpath(fd, path);
        return 0;
    }
    int rc = connect((SOCKET)(uintptr_t)fd, a, len);
    if (rc == 0) return 0;
    int e = WSAGetLastError();
    /* POSIX 的非阻塞连接语义：winsock 用 WSAEWOULDBLOCK 表示「连接进行中」，
     * 对应 errno 的 **EINPROGRESS**（不是 EAGAIN）。runtime 的 HTTP 客户端按
     * `errno != EINPROGRESS` 判失败 ⇒ 这里必须按 POSIX 口径翻，否则非阻塞
     * connect 一律被当成连接失败（实测：http_get 报「连接失败 (11)」）。 */
    if (e == WSAEWOULDBLOCK || e == WSAEINPROGRESS) { errno = EINPROGRESS; return -1; }
    errno = px_wsa_to_errno(e);
    return -1;
}
/* W38 前置钩子的声明与 O_NONBLOCK 记录表已在文件前部（见 §0 之后） */

int px_win_send(int fd, const void *buf, size_t n, int flags) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
    int rc = send((SOCKET)(INT_PTR)fd, (const char *)buf, (int)n, flags);
    if (rc < 0) errno = px_wsa_to_errno(WSAGetLastError());
    return rc;
}
int px_win_recv(int fd, void *buf, size_t n, int flags) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
    /* W38：IOCP 后端管理下的连接，数据先落「预读缓冲」，这里必须从缓冲取 ——
     * 否则预读把数据吞掉，上层再 recv 就永远等不到（这是 IOCP 改造最高危的坑，
     * 见 docs/IOCP_DESIGN.md §5 风险 1）。 */
    if (px_io_mode_on()) {
        int r = px_io_fd_recv(fd, buf, n, flags);
        if (r != -2) return r;
    }
    int rc = recv((SOCKET)(INT_PTR)fd, (char *)buf, (int)n, flags);
    if (rc < 0) {
        int we = WSAGetLastError();
        /* W58：SO_RCVTIMEO 到期时 winsock 报 **WSAETIMEDOUT**，而 POSIX 报 EAGAIN/EWOULDBLOCK
         *   ⇒ 同一份 `tcp_recv_ex(fd, n)` 在 Linux 上得到 `timeout=true`、在 Windows 上得到
         *   「硬错误 errno=138」，任何「按 timeout 分支重试」的代码在 Windows 上直接走失败路径。
         *   实测（W58，pxfd magnet）：Windows 侧读超时全被判成 err，与 Linux 语义不一致。
         *   这里只对 **recv 路径**做等价映射（connect 的超时仍由 poll 判定、保留 ETIMEDOUT 文案），
         *   恢复 POSIX「读超时 = EAGAIN」这一条外部可见语义。 */
        if (we == WSAETIMEDOUT) errno = EAGAIN;
        else errno = px_wsa_to_errno(we);
    }
    return rc;
}
/* W08 附带修：`read()/write()` 在 POSIX 上对**套接字**与**文件**是同一组调用
 *   （`unix_connect()` 返回的 fd 就是靠 read/write 收发的）。而 Windows 的
 *   CRT `_read/_write` 不认套接字句柄 ⇒ `write(sockfd, …)` 直接 EBADF。
 *   实测症状：AF_UNIX 服务端/客户端一旦走 read/write（而不是 send/recv）
 *   就静默失败（http_unix 报「连接关闭」、裸 unix_connect 写不出去）。
 *   这里按 fd 类型分派，**不改变**文件路径的行为。 */
int px_win_read(int fd, void *buf, size_t n) {
    if (px_is_sock(fd)) {
        /* W38：统一走 px_win_recv，IOCP 后端的预读缓冲才不会被绕过 */
        return px_win_recv(fd, buf, n, 0);
    }
    return _read(fd, buf, (unsigned int)n);
}
int px_win_write(int fd, const void *buf, size_t n) {
    if (px_is_sock(fd)) {
        int rc = send((SOCKET)(INT_PTR)fd, (const char *)buf, (int)n, 0);
        if (rc == SOCKET_ERROR) { errno = px_wsa_to_errno(WSAGetLastError()); return -1; }
        return rc;
    }
    return _write(fd, buf, (unsigned int)n);
}
int px_win_accept(int fd, struct sockaddr *a, int *len) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
    /* W08：降级档 —— 回环 accept 后把「路径」伪装回 sockaddr_un（与原生档同形） */
    PxUnixSlot *sl = px_unix_slot_get(fd);
    if (sl && sl->emu) {
        SOCKET s2 = accept((SOCKET)(INT_PTR)fd, NULL, NULL);
        if (s2 == INVALID_SOCKET) { errno = px_wsa_to_errno(WSAGetLastError()); return -1; }
        int nfd2 = px_sock_register(s2);
        char p2[108];
        p2[0] = '\0';
        AcquireSRWLockShared(&g_unix_lk);
        snprintf(p2, sizeof p2, "%s", sl->path);
        ReleaseSRWLockShared(&g_unix_lk);
        px_unix_slot_alloc(nfd2, 1, sl->dgram);
        px_unix_slot_setpath(nfd2, p2);
        px_unix_fill_addr(a, len, p2);
        return nfd2;
    }
    int l = len ? *len : 0;
    SOCKET s = accept((SOCKET)(INT_PTR)fd, a, len ? &l : NULL);
    if (len) *len = l;
    if (s == INVALID_SOCKET) { errno = px_wsa_to_errno(WSAGetLastError()); return -1; }
    int nfd = px_sock_register(s);
    if (sl) px_unix_slot_alloc(nfd, 0, sl->dgram);   /* 原生档：继承「这是 unix 套接字」标记 */
    return nfd;
}
int px_win_sendto(int fd, const void *buf, size_t n, int flags,
                  const struct sockaddr *a, int len) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
    int rc = sendto((SOCKET)(INT_PTR)fd, (const char *)buf, (int)n, flags, a, len);
    if (rc < 0) errno = px_wsa_to_errno(WSAGetLastError());
    return rc;
}
int px_win_recvfrom(int fd, void *buf, size_t n, int flags,
                    struct sockaddr *a, int *len) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
    int l = len ? *len : 0;
    int rc = recvfrom((SOCKET)(INT_PTR)fd, (char *)buf, (int)n, flags, a, len ? &l : NULL);
    if (len) *len = l;
    if (rc < 0) errno = px_wsa_to_errno(WSAGetLastError());
    return rc;
}
int px_win_setsockopt(int fd, int lvl, int opt, const void *val, int len) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
    /* W08 附带修：SO_RCVTIMEO / SO_SNDTIMEO 的单位不同 ——
     *   POSIX：struct timeval{sec,usec}（runtime 按这个写，见 bi_http_unix 的 180s）
     *   winsock：**DWORD 毫秒**
     * 直接透传的后果：tv_sec=2 被 winsock 当成 2 **毫秒** ⇒ 本地 unix 套接字请求
     * 几乎必然 ETIMEDOUT(138)（实测：http_unix 首次成功后全部超时）。 */
    if (lvl == SOL_SOCKET && (opt == SO_RCVTIMEO || opt == SO_SNDTIMEO) &&
        val && len >= (int)sizeof(struct timeval)) {
        const struct timeval *tv = (const struct timeval *)val;
        DWORD ms = 0;
        if (tv->tv_sec > 0 || tv->tv_usec > 0) {
            long long t = (long long)tv->tv_sec * 1000LL + (long long)tv->tv_usec / 1000LL;
            if (t <= 0) t = 1;                    /* winsock 的 0 = 永不超时，POSIX 的 0 = 无超时同理，但 ≥1 更安全 */
            if (t > 0x7FFFFFFFLL) t = 0x7FFFFFFFLL;
            ms = (DWORD)t;
        }
        int rc = setsockopt((SOCKET)(INT_PTR)fd, lvl, opt, (const char *)&ms, (int)sizeof ms);
        if (rc != 0) errno = px_wsa_to_errno(WSAGetLastError());
        return rc;
    }
    int rc = setsockopt((SOCKET)(INT_PTR)fd, lvl, opt, (const char *)val, len);
    if (rc != 0) errno = px_wsa_to_errno(WSAGetLastError());
    return rc;
}
int px_win_getsockopt(int fd, int lvl, int opt, void *val, int *len) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
    if (lvl == SOL_SOCKET && (opt == SO_RCVTIMEO || opt == SO_SNDTIMEO) &&
        val && len && *len >= (int)sizeof(struct timeval)) {
        DWORD ms = 0;
        int l2 = (int)sizeof ms;
        if (getsockopt((SOCKET)(INT_PTR)fd, lvl, opt, (char *)&ms, &l2) != 0) {
            errno = px_wsa_to_errno(WSAGetLastError());
            return -1;
        }
        struct timeval *tv = (struct timeval *)val;
        tv->tv_sec = (long)(ms / 1000u);
        tv->tv_usec = (long)((ms % 1000u) * 1000u);
        *len = (int)sizeof(struct timeval);
        return 0;
    }
    int rc = getsockopt((SOCKET)(INT_PTR)fd, lvl, opt, (char *)val, len);
    if (rc != 0) errno = px_wsa_to_errno(WSAGetLastError());
    return rc;
}
int px_win_shutdown(int fd, int how) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
    int rc = shutdown((SOCKET)(INT_PTR)fd, how);
    if (rc != 0) errno = px_wsa_to_errno(WSAGetLastError());
    return rc;
}
int px_win_getpeername(int fd, struct sockaddr *a, int *len) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
    PxUnixSlot *sl = px_unix_slot_get(fd);
    if (sl && sl->path[0]) return px_unix_fill_addr(a, len, sl->path);
    int rc = getpeername((SOCKET)(INT_PTR)fd, a, len);
    if (rc != 0) errno = px_wsa_to_errno(WSAGetLastError());
    return rc;
}
int px_win_getsockname(int fd, struct sockaddr *a, int *len) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
    PxUnixSlot *sl = px_unix_slot_get(fd);
    if (sl && sl->path[0]) return px_unix_fill_addr(a, len, sl->path);
    int rc = getsockname((SOCKET)(INT_PTR)fd, a, len);
    if (rc != 0) errno = px_wsa_to_errno(WSAGetLastError());
    return rc;
}

/* socketpair：【真实现】回环 TCP 对（POSIX 语义：双向、全双工） */
int px_win_socketpair(int domain, int type, int proto, int sv[2]) {
    (void)domain; (void)proto;
    SOCKET l = INVALID_SOCKET, a = INVALID_SOCKET, b = INVALID_SOCKET;
    struct sockaddr_in sa;
    int len = sizeof(sa);
    if (px_win_wsa_startup() != 0) { errno = ENOSYS; return -1; }
    l = socket(AF_INET, (type == SOCK_STREAM ? SOCK_STREAM : SOCK_DGRAM), 0);
    if (l == INVALID_SOCKET) goto fail;
    memset(&sa, 0, sizeof(sa));
    sa.sin_family = AF_INET;
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    sa.sin_port = 0;
    if (bind(l, (struct sockaddr *)&sa, sizeof(sa)) != 0) goto fail;
    if (listen(l, 1) != 0) goto fail;
    if (getsockname(l, (struct sockaddr *)&sa, &len) != 0) goto fail;
    a = socket(AF_INET, SOCK_STREAM, 0);
    if (a == INVALID_SOCKET) goto fail;
    if (connect(a, (struct sockaddr *)&sa, sizeof(sa)) != 0) goto fail;
    b = accept(l, NULL, NULL);
    if (b == INVALID_SOCKET) goto fail;
    closesocket(l);
    sv[0] = px_sock_register(a);
    sv[1] = px_sock_register(b);
    return 0;
fail:
    errno = px_wsa_to_errno(WSAGetLastError());
    if (l != INVALID_SOCKET) closesocket(l);
    if (a != INVALID_SOCKET) closesocket(a);
    if (b != INVALID_SOCKET) closesocket(b);
    return -1;
}

/* ============================================================
 * 3. poll（【真实现】套接字 WSAPoll + 管道 PeekNamedPipe）
 * ------------------------------------------------------------
 * 与文档 §5 第 4 条的差异：这里**不用** WSAPoll 处理非套接字句柄
 * （Win10 1809 前对已关闭 socket 会返回 WSAENOTSOCK）。混合场景改为
 * 「套接字 WSAPoll(0) + 非套接字逐个探测」的短循环，最长 10ms 粒度。
 * ============================================================ */
static int px_fd_readable_pipe(HANDLE h) {
    DWORD avail = 0;
    if (PeekNamedPipe(h, NULL, 0, NULL, &avail, NULL)) return avail > 0 ? 1 : 0;
    DWORD e = GetLastError();
    /* 写端已关 = 读到 EOF（Linux 的 POLLIN|POLLHUP）：
     * 不这样映射，父进程等管道 EOF 时会**永久空转**（实测 os_capture 挂死）。 */
    if (e == ERROR_BROKEN_PIPE || e == ERROR_PIPE_NOT_CONNECTED || e == ERROR_HANDLE_EOF)
        return -2;
    return -1;                                 /* 不是管道 */
}

/* 注意：winsock2.h 已 `typedef struct pollfd { SOCKET fd; ... }`，
 * 故 fds[i].fd 的类型是 SOCKET（64 位无符号）。runtime 传 -1 表示「忽略」，
 * 落到 SOCKET 就是全 1 ⇒ 这里统一用 px_poll_active() 判定。 */
static int px_poll_active(SOCKET fd) {
    return !(fd == (SOCKET)(INT_PTR)-1 || (int)(INT_PTR)fd < 0);
}

int poll(struct pollfd *fds, nfds_t n, int timeout_ms) {
    if (n == 0) {
        if (timeout_ms > 0) Sleep((DWORD)timeout_ms);
        return 0;
    }
    int only_sock = 1;
    nfds_t i;
    for (i = 0; i < n; i++) {
        if (px_poll_active(fds[i].fd) && !px_is_sock((int)(INT_PTR)fds[i].fd)) { only_sock = 0; break; }
    }

    if (only_sock) {
        WSAPOLLFD *ws = (WSAPOLLFD *)calloc((size_t)n, sizeof(WSAPOLLFD));
        if (!ws) { errno = ENOMEM; return -1; }
        for (i = 0; i < n; i++) {
            ws[i].fd = fds[i].fd;
            ws[i].events = fds[i].events;
            ws[i].revents = 0;
        }
        int rc = WSAPoll(ws, (ULONG)n, timeout_ms);
        if (rc < 0) {
            errno = px_wsa_to_errno(WSAGetLastError());
            free(ws);
            return -1;
        }
        for (i = 0; i < n; i++) fds[i].revents = ws[i].revents;
        free(ws);
        return rc;
    }

    /* 混合：以 deadline 为界轮询 */
    ULONGLONG deadline = (timeout_ms < 0) ? 0ULL
                       : GetTickCount64() + (ULONGLONG)timeout_ms;
    for (;;) {
        int ready = 0;
        for (i = 0; i < n; i++) {
            fds[i].revents = 0;
            int fd = (int)(INT_PTR)fds[i].fd;
            if (!px_poll_active(fds[i].fd)) continue;
            if (px_is_sock(fd)) {
                WSAPOLLFD w1;
                w1.fd = (SOCKET)(INT_PTR)fd;
                w1.events = fds[i].events;
                w1.revents = 0;
                if (WSAPoll(&w1, 1, 0) > 0 && w1.revents) {
                    fds[i].revents = w1.revents;
                    ready++;
                }
            } else {
                HANDLE h = (HANDLE)_get_osfhandle(fd);
                if (h == INVALID_HANDLE_VALUE || h == NULL) {
                    fds[i].revents = POLLNVAL;
                    ready++;
                    continue;
                }
                DWORD ft = GetFileType(h);
                if (ft == FILE_TYPE_PIPE) {
                    int r = px_fd_readable_pipe(h);
                    if (r > 0 && (fds[i].events & POLLIN)) { fds[i].revents |= POLLIN; ready++; }
                    else if (r == -2) {
                        /* 写端已关：读端「可读」+ HUP，read() 立刻返回 0 ⇒ 上层能看见 EOF */
                        if (fds[i].events & POLLIN) fds[i].revents |= POLLIN;
                        fds[i].revents |= POLLHUP;
                        ready++;
                    } else if (r < 0 && (fds[i].events & POLLOUT)) { fds[i].revents |= POLLOUT; ready++; }
                } else {
                    /* 磁盘文件：读写恒就绪（与 Linux 的普通文件语义一致） */
                    fds[i].revents = fds[i].events & (POLLIN | POLLOUT);
                    if (fds[i].revents) ready++;
                }
            }
        }
        if (ready > 0) return ready;
        if (timeout_ms == 0) return 0;
        if (timeout_ms > 0 && GetTickCount64() >= deadline) return 0;
        Sleep(1);
    }
}

/* ============================================================
 * 4. epoll（【真实现】WSAPoll + PeekNamedPipe 级联，水平触发）
 * ------------------------------------------------------------
 * 为什么不用 IOCP：runtime 的事件循环是「取一次就绪集合」的 LT 模型
 * （epoll_wait 返回可读/可写列表），IOCP 是完成端口（每投递一次完成包），
 * 语义不同、要改调用点。这里用 WSAPoll 把 epoll 的**观测语义**模拟出来，
 * 调用点零改动。
 *
 * 覆盖：EPOLLIN / EPOLLOUT / EPOLLERR / EPOLLHUP / EPOLLRDHUP（LT）
 * 限制：① EPOLLET 被接受但按 LT 处理——不会漏事件，只可能重复通知；
 *       ② 单实例 fd 数不再固定为 256：注册表按需堆分配扩容（默认上限
 *          65536，环境变量 PX_EP_ITEMS 可收紧）。W18 自证：WSAPoll 本身在
 *          wine/Windows 下没有 64/256 的 fd 硬限（1024 也正常，见
 *          tests/win32/probe/w18_pollcap.c）；旧的卡点是定长数组 →
 *          epoll_ctl ADD 超 256 直接 ENOSPC，连接登记失败就永远等不到事件；
 *       ③ 套接字走 WSAPoll（真等待、不空转），管道/控制台走 PeekNamedPipe，
 *          有管道时把等待切成 ≤10ms 片（Windows 没有「管道可读」的可等待对象）。
 * ============================================================ */
#define PX_EP_MAX_INST        32
#define PX_EP_MIN_ITEM        256        /* 首个分片大小（也是旧上限，负控用） */
#define PX_EP_ABS_MAX_ITEMS   65536      /* 硬上限：防野指针/DoS 式暴涨 */
#define PX_EP_BASE            0x6E000000 /* 伪 fd 基址：与 CRT/socket fd 不会相撞 */

typedef struct {
    int fd;
    int is_sock;
    unsigned int events;
    unsigned long long u64;
    int used;
} px_ep_item;

typedef struct {
    int used;
    int cap;            /* it 的容量（0 = 未分配） */
    int nused;          /* 已登记条目数 */
    int backend;        /* W38：0 = WSAPoll 后端（默认）/ 1 = IOCP 后端 */
    px_ep_item *it;     /* 堆分配，按需翻倍 */
} px_ep_inst;

static px_ep_inst g_ep_inst[PX_EP_MAX_INST];
static CRITICAL_SECTION g_ep_cs;
static volatile LONG g_ep_cs_init = 0;
static volatile LONG g_ep_limit = -1;

static void px_ep_lock(void) {
    if (InterlockedCompareExchange(&g_ep_cs_init, 1, 0) == 0)
        InitializeCriticalSection(&g_ep_cs);
    EnterCriticalSection(&g_ep_cs);
}
static void px_ep_unlock(void) { LeaveCriticalSection(&g_ep_cs); }

/* 单实例条目上限：默认 PX_EP_ABS_MAX_ITEMS，可用 PX_EP_ITEMS 收紧（负控） */
static int px_ep_item_limit(void) {
    LONG v = g_ep_limit;
    if (v >= 0) return (int)v;
    int d = PX_EP_ABS_MAX_ITEMS;
    const char *e = getenv("PX_EP_ITEMS");
    if (e) {
        int x = atoi(e);
        if (x > 0 && x <= PX_EP_ABS_MAX_ITEMS) d = x;
    }
    if (InterlockedCompareExchange(&g_ep_limit, d, -1) != -1) return (int)g_ep_limit;
    return d;
}

static px_ep_inst *px_ep_get_locked(int epfd) {
    int i = epfd - PX_EP_BASE;
    if (i < 0 || i >= PX_EP_MAX_INST) return NULL;
    if (!g_ep_inst[i].used) return NULL;
    return &g_ep_inst[i];
}

/* 保证容量 ≥ need；到上限返回 NULL */
static px_ep_item *px_ep_reserve(px_ep_inst *ep, int need) {
    if (need <= ep->cap && ep->it) return ep->it;
    int limit = px_ep_item_limit();
    int ncap = ep->cap > 0 ? ep->cap : PX_EP_MIN_ITEM;
    while (ncap < need && ncap < limit) ncap = (ncap > limit / 2) ? limit : ncap * 2;
    if (ncap < need) return NULL;                    /* 超上限 */
    px_ep_item *ni = (px_ep_item *)realloc(ep->it, sizeof(px_ep_item) * (size_t)ncap);
    if (!ni) return NULL;
    if (ncap > ep->cap)
        memset(ni + ep->cap, 0, sizeof(px_ep_item) * (size_t)(ncap - ep->cap));
    ep->it = ni;
    ep->cap = ncap;
    return ni;
}

/* W38：改名 —— 公开的 epoll_* 变成后端分派器（见 4b 节），本函数是 poll 后端 */
static int px_ep_poll_create1(int flags) {
    (void)flags;
    px_ep_lock();
    for (int i = 0; i < PX_EP_MAX_INST; i++) {
        if (!g_ep_inst[i].used) {
            g_ep_inst[i].used  = 1;
            g_ep_inst[i].cap   = 0;
            g_ep_inst[i].nused = 0;
            g_ep_inst[i].backend = 0;      /* W38：由公开的 epoll_create1 覆盖 */
            g_ep_inst[i].it    = NULL;
            px_ep_unlock();
            return PX_EP_BASE + i;
        }
    }
    px_ep_unlock();
    errno = EMFILE;
    return -1;
}

static int px_ep_poll_ctl(int epfd, int op, int fd, struct epoll_event *ev) {
    if (fd < 0) { errno = EBADF; return -1; }
    px_ep_lock();
    px_ep_inst *ep = px_ep_get_locked(epfd);
    if (!ep) { px_ep_unlock(); errno = EBADF; return -1; }

    int slot = -1;
    for (int i = 0; i < ep->cap; i++)
        if (ep->it[i].used && ep->it[i].fd == fd) { slot = i; break; }

    if (op == EPOLL_CTL_ADD) {
        if (slot >= 0) { px_ep_unlock(); errno = EEXIST; return -1; }
        /* 有空槽先复用，否则扩容（扩容在第 nused 个位置后追加） */
        for (int i = 0; i < ep->cap; i++)
            if (!ep->it[i].used) { slot = i; break; }
        if (slot < 0) {
            slot = ep->nused;
            if (!px_ep_reserve(ep, slot + 1)) {
                int lim = px_ep_item_limit();
                px_ep_unlock();
                errno = (ep->nused >= lim) ? ENOSPC : ENOMEM;
                return -1;
            }
        }
        ep->it[slot].used    = 1;
        ep->it[slot].fd      = fd;
        ep->it[slot].is_sock = px_is_sock(fd);
        ep->it[slot].events  = ev ? ev->events : 0;
        ep->it[slot].u64     = ev ? ev->data.u64 : 0;
        ep->nused++;
        if (ev && (ev->events & EPOLLET))
            px_win_shim_note("epoll(EPOLLET)", "Windows 侧按水平触发模拟：不漏事件，但可能重复通知");
        px_ep_unlock();
        return 0;
    }
    if (op == EPOLL_CTL_MOD) {
        if (slot < 0) { px_ep_unlock(); errno = ENOENT; return -1; }
        ep->it[slot].events = ev ? ev->events : 0;
        ep->it[slot].u64    = ev ? ev->data.u64 : 0;
        px_ep_unlock();
        return 0;
    }
    if (op == EPOLL_CTL_DEL) {
        if (slot < 0) { px_ep_unlock(); errno = ENOENT; return -1; }
        ep->it[slot].used = 0;
        if (ep->nused > 0) ep->nused--;
        px_ep_unlock();
        return 0;
    }
    px_ep_unlock();
    errno = EINVAL;
    return -1;
}

static unsigned int px_ep_from_poll(short re) {
    unsigned int e = 0;
    if (re & (POLLIN | POLLRDNORM | POLLPRI)) e |= EPOLLIN;
    if (re & (POLLOUT | POLLWRNORM))          e |= EPOLLOUT;
    if (re & POLLERR)                          e |= EPOLLERR;
    if (re & POLLHUP)                          e |= EPOLLHUP;
    if (re & POLLNVAL)                         e |= EPOLLERR | EPOLLHUP;
    return e;
}

/* 管道/控制台/普通文件的就绪探测（Windows 无「可读」内核事件，只能问） */
static unsigned int px_ep_probe_handle(int fd, unsigned int want) {
    unsigned int got = 0;
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    if (h == INVALID_HANDLE_VALUE) return EPOLLERR | EPOLLHUP;
    if (want & EPOLLIN) {
        DWORD avail = 0;
        if (PeekNamedPipe(h, NULL, 0, NULL, &avail, NULL)) {
            if (avail > 0) got |= EPOLLIN;
        } else {
            DWORD e = GetLastError();
            if (e == ERROR_BROKEN_PIPE || e == ERROR_PIPE_NOT_CONNECTED || e == ERROR_HANDLE_EOF) {
                got |= EPOLLIN | EPOLLHUP;     /* 写端已关：可读 + HUP（read 返回 0） */
            } else {
                /* 非管道（磁盘文件/控制台）：读恒就绪，与 Linux 普通文件语义一致 */
                got |= EPOLLIN;
            }
        }
    }
    if (want & EPOLLOUT) got |= EPOLLOUT;
    return got;
}

/* 每线程的快照缓冲（避免每次 epoll_wait 都 malloc；WSAPoll 的 fd 数在
 * wine/Windows 下没有 64/256 硬限 —— W18 实测 1024 正常） */
typedef struct {
    WSAPOLLFD *pfds;
    int *pidx;
    unsigned long long *pdat;
    int *pfdv;
    unsigned long long *pdatv;
    unsigned int *pewant;
    int cap;
} px_ep_scratch;
static __thread px_ep_scratch t_eps;

static int px_ep_scratch_need(int n) {
    if (t_eps.cap >= n) return 0;
    int nc = t_eps.cap > 0 ? t_eps.cap : PX_EP_MIN_ITEM;
    while (nc < n) nc *= 2;
    WSAPOLLFD *a = (WSAPOLLFD *)realloc(t_eps.pfds, sizeof(WSAPOLLFD) * (size_t)nc);
    if (!a) return -1;
    t_eps.pfds = a;
    int *b = (int *)realloc(t_eps.pidx, sizeof(int) * (size_t)nc);
    if (!b) return -1;
    t_eps.pidx = b;
    unsigned long long *c = (unsigned long long *)realloc(t_eps.pdat, sizeof(unsigned long long) * (size_t)nc);
    if (!c) return -1;
    t_eps.pdat = c;
    int *d = (int *)realloc(t_eps.pfdv, sizeof(int) * (size_t)nc);
    if (!d) return -1;
    t_eps.pfdv = d;
    unsigned long long *e = (unsigned long long *)realloc(t_eps.pdatv, sizeof(unsigned long long) * (size_t)nc);
    if (!e) return -1;
    t_eps.pdatv = e;
    unsigned int *f = (unsigned int *)realloc(t_eps.pewant, sizeof(unsigned int) * (size_t)nc);
    if (!f) return -1;
    t_eps.pewant = f;
    t_eps.cap = nc;
    return 0;
}

/* W24 取证（PX_EVSTAT=1）：epoll_wait 每次调用的「重建 WSAPoll 数组」与 WSAPoll 本身
 * 各花多少。W19/W20 在 700~2000 并发档整体变慢，怀疑「唤醒 ⇒ 每轮全量重建/全扫」在
 * wine 上代价过高。只观测，默认零输出。 */
static long long px_epst_us(void) {
    static LARGE_INTEGER f; static int init = 0;
    if (!init) { QueryPerformanceFrequency(&f); init = 1; }
    LARGE_INTEGER c; QueryPerformanceCounter(&c);
    return (long long)((double)c.QuadPart * 1000000.0 / (double)f.QuadPart);
}
static int g_epst = -1;
static long long g_epst_calls = 0, g_epst_build = 0, g_epst_poll = 0, g_epst_np = 0, g_epst_ev = 0;

static int px_ep_poll_wait(int epfd, struct epoll_event *evs, int maxev, int timeout_ms) {
    if (!evs || maxev <= 0) { errno = EINVAL; return -1; }
    if (g_epst < 0) {
        const char* es = getenv("PX_EVSTAT");
        g_epst = (es && *es && *es != '0') ? 1 : 0;
    }
    int infinite = (timeout_ms < 0);
    ULONGLONG t0 = GetTickCount64();
    ULONGLONG deadline = t0 + (ULONGLONG)timeout_ms;

    for (;;) {
        int np = 0, npipe = 0;
        long long _b0 = g_epst > 0 ? px_epst_us() : 0;

        px_ep_lock();
        px_ep_inst *ep = px_ep_get_locked(epfd);
        if (!ep) { px_ep_unlock(); errno = EBADF; return -1; }
        int need = ep->nused > 0 ? ep->nused : 1;
        px_ep_unlock();
        if (px_ep_scratch_need(need) != 0) { errno = ENOMEM; return -1; }

        px_ep_lock();
        ep = px_ep_get_locked(epfd);
        if (!ep) { px_ep_unlock(); errno = EBADF; return -1; }
        for (int i = 0; i < ep->cap; i++) {
            if (!ep->it[i].used) continue;
            if (ep->it[i].is_sock) {
                t_eps.pfds[np].fd = (SOCKET)(uintptr_t)ep->it[i].fd;
                t_eps.pfds[np].events = 0;
                if (ep->it[i].events & (EPOLLIN | EPOLLRDHUP)) t_eps.pfds[np].events |= POLLIN;
                if (ep->it[i].events & EPOLLOUT)                t_eps.pfds[np].events |= POLLOUT;
                t_eps.pfds[np].revents = 0;
                t_eps.pidx[np] = i;
                t_eps.pdat[np] = ep->it[i].u64;
                np++;
            } else {
                t_eps.pfdv[npipe]    = ep->it[i].fd;
                t_eps.pewant[npipe]  = ep->it[i].events;
                t_eps.pdatv[npipe]   = ep->it[i].u64;
                npipe++;
            }
        }
        px_ep_unlock();

        if (g_epst > 0) {
            long long _b1 = px_epst_us();
            g_epst_build += _b1 - _b0;
            int _ret_total = 0;
            /* WSAPoll 计时在下方返回后累计（此处仅记录重建耗时） */
            (void)_ret_total;
        }

        int slice;
        if (infinite) {
            slice = npipe ? 10 : -1;
        } else {
            long long left = (long long)(deadline - GetTickCount64());
            if (left < 0) left = 0;
            slice = (int)(left > 0x7fffffff ? 0x7fffffff : left);
            if (npipe && slice > 10) slice = 10;
        }

        if (np > 0) {
            long long _p0 = g_epst > 0 ? px_epst_us() : 0;
            int pr = WSAPoll(t_eps.pfds, (ULONG)np, (slice == 0 && npipe == 0) ? 0 : slice);
            if (g_epst > 0) g_epst_poll += px_epst_us() - _p0;
            if (pr == SOCKET_ERROR) { errno = px_wsa_to_errno(WSAGetLastError()); return -1; }
        } else if (slice != 0) {
            Sleep(slice < 0 ? 1 : (slice > 10 ? 10 : slice));
        }

        int out = 0;
        for (int k = 0; k < np && out < maxev; k++) {
            if (!t_eps.pfds[k].revents) continue;
            evs[out].events   = px_ep_from_poll(t_eps.pfds[k].revents);
            evs[out].data.u64 = t_eps.pdat[k];
            out++;
        }
        for (int k = 0; k < npipe && out < maxev; k++) {
            unsigned int got = px_ep_probe_handle(t_eps.pfdv[k], t_eps.pewant[k]);
            if (!got) continue;
            evs[out].events   = got;
            evs[out].data.u64 = t_eps.pdatv[k];
            out++;
        }
        if (g_epst > 0) {
            g_epst_calls++; g_epst_np += np; g_epst_ev += out;
            if (g_epst_calls % 100 == 0) {
                fprintf(stderr, "[epstat] n=%lld np_avg=%lld build_avg=%lldus poll_avg=%lldus out_avg=%lld\n",
                        g_epst_calls, g_epst_np / 100, g_epst_build / 100, g_epst_poll / 100, g_epst_ev / 100);
                g_epst_np = g_epst_build = g_epst_poll = g_epst_ev = 0;
            }
        }
        if (out > 0) return out;
        if (timeout_ms == 0) return 0;
        if (!infinite && GetTickCount64() >= deadline) return 0;
    }
}

/* ============================================================
 * 4b. epoll 后端分派 + IOCP 后端（W38 = IOCP_DESIGN §4 阶段 B1 + B2a）
 * ------------------------------------------------------------
 * 为什么要有这一节：4 节的 poll 后端是「问一次，内核告诉我现在谁就绪」
 * （水平触发），每次 epoll_wait 都要把登记表重建一遍 WSAPoll 数组并整体重扫
 * —— 真机实测 c=100/300/700 的 p99 = 23.6 / 77.6 / 192 ms，而 p50 恒在
 * 1.7 ms（docs/W34_REALBOX_LOADGEN.md），这就是 O(n) 重扫的形状。
 *
 * IOCP 是「投递一次，完成一次」，取走即消费。**不改任何调用点**的做法是：
 *   ① 每连接常驻一块预读缓冲（PX_IOCP_BUF，默认 64K）——完成包一到就把数据
 *      搬进缓冲（不是只置位标志），这是「取走即入缓冲」，堵住事件丢失；
 *   ② epoll_wait 观察「缓冲非空 ⇒ EPOLLIN」——这才是真水平触发；
 *   ③ 上层 recv 先吃缓冲，吃空后才重新投递 WSARecv —— 天然背压，
 *      不需要每次连接都常驻满 64K 未读数据；
 *   ④ 关闭前 CancelIoEx，取消包到达后才释放连接对象 —— 防 fd 复用串扰。
 *
 * 开关：PX_WIN_IO = poll（默认）| iocp
 *   两档跑同一套判据（tests/win32/run_w38_iocp.sh），失败可一键退回 poll。
 *
 * 锁序（必须遵守，否则死锁）：ep 锁 → io 锁 是**禁止**的嵌套方向。
 *   本节的约定：所有 px_io_*_locked 函数要求调用者已持 io 锁；
 *   需要同时看两边时，先在 ep 锁内抄出 fd 列表，释放 ep 锁再取 io 锁。
 * ============================================================ */
#define PX_IO_MAP_SLOTS   65536        /* 连接表槽数（2 的幂） */
#define PX_IO_DEF_BUF     65536        /* 每连接预读缓冲字节数 */

#ifndef ECANCELED
#define ECANCELED 125
#endif

typedef struct px_io_conn {
    SOCKET      s;
    int         fd;
    unsigned int events;               /* 用户订阅的 EPOLL* 位 */
    unsigned long long u64;
    char       *rbuf;
    int         rcap, rlen, roff;      /* 有效数据区间 [roff, rlen) */
    OVERLAPPED  rov;
    volatile LONG rpend;               /* 1 = 有 WSARecv 在外 */
    int         eof;                   /* 对端关闭（读到 0 字节） */
    int         rerr;
    int         errcode;
    int         dying;                 /* 已 detach，等取消包收尾 */
    int         neg_reported;          /* 负控专用：已报过一次 EPOLLIN（PX_IOCP_NEG=1） */
    int         is_listen;             /* 监听套接字：不能投递 WSARecv（B2a 用 WSAPoll 探测，
                                        * AcceptEx 池是 B3 阶段的工作） */
} px_io_conn;

static px_io_conn *g_io_map[PX_IO_MAP_SLOTS];
static SRWLOCK     g_io_lk = SRWLOCK_INIT;
static HANDLE      g_io_port = NULL;
static volatile LONG g_io_mode = -1;   /* -1 未定 / 0 poll / 1 iocp */
static volatile LONG g_io_nconn = 0;
static volatile LONG g_io_peak  = 0;

static unsigned px_io_hash(int fd) {
    return ((unsigned)fd * 2654435761u) & (unsigned)(PX_IO_MAP_SLOTS - 1);
}

/* 要求持 io 锁 */
static px_io_conn *px_io_lookup_locked(int fd) {
    unsigned h = px_io_hash(fd);
    for (unsigned i = 0; i < PX_IO_MAP_SLOTS; i++) {
        px_io_conn *c = g_io_map[(h + i) & (unsigned)(PX_IO_MAP_SLOTS - 1)];
        if (!c) return NULL;
        if (c->fd == fd) return c;
    }
    return NULL;
}

/* 要求持 io 锁；要求 c->rpend == 0 */
static void px_io_unmap_locked(px_io_conn *c) {
    unsigned mask = (unsigned)(PX_IO_MAP_SLOTS - 1);
    unsigned h = px_io_hash(c->fd);
    for (unsigned i = 0; i < PX_IO_MAP_SLOTS; i++) {
        unsigned k = (h + i) & mask;
        if (g_io_map[k] == c) {
            /* 开放寻址：向后搬移同簇条目 */
            g_io_map[k] = NULL;
            unsigned j = (k + 1) & mask;
            while (g_io_map[j]) {
                px_io_conn *m = g_io_map[j];
                unsigned home = px_io_hash(m->fd);
                int movable = (k <= j) ? (home <= k || home > j)
                                       : (home <= k && home > j);
                if (movable) { g_io_map[k] = m; g_io_map[j] = NULL; k = j; }
                j = (j + 1) & mask;
            }
            break;
        }
    }
    free(c->rbuf);
    c->rbuf = NULL;
    free(c);
    InterlockedDecrement(&g_io_nconn);
}

/* 要求持 io 锁 */
static int px_io_post_read_locked(px_io_conn *c) {
    if (c->rpend || c->eof || c->rerr || c->dying) return 0;
    if (c->roff < c->rlen) {
        if (c->roff > 0) {                                  /* 压缩 */
            int n = c->rlen - c->roff;
            memmove(c->rbuf, c->rbuf + c->roff, (size_t)n);
            c->roff = 0;
            c->rlen = n;
        }
        if (c->rlen >= c->rcap) return 0;                   /* 缓冲满 → 背压 */
    } else {
        c->roff = c->rlen = 0;
    }
    memset(&c->rov, 0, sizeof c->rov);
    WSABUF wb;
    wb.buf = c->rbuf + c->rlen;
    wb.len = (ULONG)(c->rcap - c->rlen);
    DWORD got = 0, flags = 0;
    int rc = WSARecv(c->s, &wb, 1, &got, &flags, &c->rov, NULL);
    if (rc == 0) {                  /* 同步完成：完成包仍会入队（Windows 语义） */
        InterlockedExchange(&c->rpend, 1);
        return 0;
    }
    int e = WSAGetLastError();
    if (e == WSA_IO_PENDING) { InterlockedExchange(&c->rpend, 1); return 0; }
    c->rerr = 1;
    c->errcode = px_wsa_to_errno(e);
    return -1;
}

/* 取一个完成包并记账（任何实例的连接都可能被取到 —— 这是完成端口的固有性质，
 * 数据一进缓冲就不会丢，别的实例下次 wait 自然能看见）。
 * 返回 1 = 处理了一个包 / 0 = 超时 / -1 = 端口失效 */
static int px_io_reap(int timeout_ms) {
    if (!g_io_port) return 0;
    DWORD bytes = 0;
    ULONG_PTR key = 0;
    OVERLAPPED *ov = NULL;
    BOOL ok = GetQueuedCompletionStatus(g_io_port, &bytes, &key, &ov,
                                        (DWORD)(timeout_ms < 0 ? INFINITE : timeout_ms));
    if (!ok && !ov) {
        if (GetLastError() == WAIT_TIMEOUT) return 0;
        return -1;
    }
    if (!key || !ov) return 0;
    px_io_conn *c = (px_io_conn *)key;
    int status = (int)(LONG)ov->Internal;          /* NTSTATUS */

    AcquireSRWLockExclusive(&g_io_lk);
    if (ov == &c->rov) {
        InterlockedExchange(&c->rpend, 0);
        if (c->dying) {
            px_io_unmap_locked(c);                 /* 取消包到了，可以还堆 */
        } else if (status != 0) {
            if ((unsigned)status == 0xC0000120u) { /* STATUS_CANCELLED */
                c->rerr = 1; c->errcode = ECANCELED;
            } else {
                c->rerr = 1; c->errcode = px_wsa_to_errno(WSAGetLastError());
            }
        } else if (bytes == 0) {
            c->eof = 1;
        } else {
            c->rlen += (int)bytes;                 /* 取走即入缓冲 */
            px_io_post_read_locked(c);             /* 还有空间就继续预读 */
        }
    }
    ReleaseSRWLockExclusive(&g_io_lk);
    return 1;
}

/* 要求持 io 锁：登记/更新连接（含完成端口关联与首个读投递） */
static int px_io_attach_locked(int fd, unsigned int events, unsigned long long u64) {
    px_io_conn *c = px_io_lookup_locked(fd);
    if (c) {
        c->events = events;
        c->u64 = u64;
        if (events & (EPOLLIN | EPOLLRDHUP)) px_io_post_read_locked(c);
        return 0;
    }
    const char *bs = getenv("PX_IOCP_BUF");
    int cap = PX_IO_DEF_BUF;
    if (bs && *bs) {
        int x = atoi(bs);
        if (x >= 4096 && x <= (16 << 20)) cap = x;
    }
    c = (px_io_conn *)calloc(1, sizeof *c);
    if (!c) { errno = ENOMEM; return -1; }
    c->rbuf = (char *)malloc((size_t)cap);
    if (!c->rbuf) { free(c); errno = ENOMEM; return -1; }
    c->s = (SOCKET)(INT_PTR)fd;
    c->fd = fd;
    c->events = events;
    c->u64 = u64;
    c->rcap = cap;

    if (!CreateIoCompletionPort((HANDLE)c->s, g_io_port, (ULONG_PTR)c, 0)) {
        int e = (int)GetLastError();
        free(c->rbuf);
        free(c);
        (void)e;
        errno = EIO;
        return -1;
    }
    unsigned mask = (unsigned)(PX_IO_MAP_SLOTS - 1);
    unsigned h = px_io_hash(fd);
    for (unsigned i = 0; i < PX_IO_MAP_SLOTS; i++) {
        unsigned k = (h + i) & mask;
        if (!g_io_map[k]) { g_io_map[k] = c; break; }
        if (i + 1 == PX_IO_MAP_SLOTS) {
            free(c->rbuf); free(c);
            errno = ENOSPC;
            return -1;
        }
    }
    long n = InterlockedIncrement(&g_io_nconn);
    if (n > g_io_peak) InterlockedExchange(&g_io_peak, n);
    /* 监听套接字没有「可读数据」这回事：对它投 WSARecv 只会拿到 WSAENOTCONN
     * 并被记成 rerr，之后 epoll_wait 恒报 EPOLLIN|EPOLLERR ⇒ 上层忙轮询 accept。
     * 实测症状（W38 首跑）：IOCP 档 50 个 keep-alive 请求只有 12 个成功。
     * B2a 阶段先用 WSAPoll(0ms) 探测监听套接字；AcceptEx 预投递池放 B3。 */
    {
        int acc = 0, alen = (int)sizeof acc;
        if (getsockopt(c->s, SOL_SOCKET, SO_ACCEPTCONN, (char *)&acc, &alen) == 0 && acc)
            c->is_listen = 1;
    }
    if (!c->is_listen && (events & (EPOLLIN | EPOLLRDHUP))) px_io_post_read_locked(c);
    return 0;
}

/* 负控开关（只用于自证判据能抓到「事件丢失」，生产恒为 0）
 *   PX_IOCP_NEG=1 → epoll_wait 对每个连接只报一次 EPOLLIN（错误实现）
 * 判据纪律：正控（真 LT）必须绿、负控必须红，两者都成立才算这条判据站得住。 */
static int px_io_neg(void) {
    static int v = -1;
    if (v < 0) {
        const char *e = getenv("PX_IOCP_NEG");
        v = (e && *e && *e != '0') ? 1 : 0;
    }
    return v;
}

static int px_io_mode_on(void) {
    LONG m = g_io_mode;
    if (m >= 0) return (int)m == 1;
    const char *e = getenv("PX_WIN_IO");
    int want = (e && _stricmp(e, "iocp") == 0) ? 1 : 0;
    if (want) {
        if (!g_io_port)
            g_io_port = CreateIoCompletionPort(INVALID_HANDLE_VALUE, NULL, 0, 0);
        if (!g_io_port) {
            /* 响亮回退：这是能力缺口，不是配置选择 */
            px_win_shim_warn("IOCP", "CreateIoCompletionPort 失败，退回 WSAPoll 后端");
            want = 0;
        }
    }
    InterlockedCompareExchange(&g_io_mode, want, -1);
    return (int)g_io_mode == 1;
}

/* recv 钩子：从预读缓冲取；缓冲空则等完成包（保留 SO_RCVTIMEO 语义） */
static int px_io_fd_recv(int fd, void *buf, size_t n, int flags) {
    if (!buf || n == 0) { errno = EINVAL; return -1; }
    AcquireSRWLockExclusive(&g_io_lk);
    px_io_conn *c = px_io_lookup_locked(fd);
    if (!c) { ReleaseSRWLockExclusive(&g_io_lk); return -2; }
    if (c->is_listen) { ReleaseSRWLockExclusive(&g_io_lk); return -2; }  /* accept 走原始路径 */

    int peek = (flags & MSG_PEEK) != 0;
    DWORD tv = 0; int tlen = (int)sizeof tv;
    if (getsockopt(c->s, SOL_SOCKET, SO_RCVTIMEO, (char *)&tv, &tlen) != 0) tv = 0;
    ULONGLONG deadline = (tv ? GetTickCount64() + tv : 0);   /* 0 = 无限 */

    /* W38 首跑实测：IOCP 档 50 个 keep-alive 只有 21 个成功。原因是服务面在
     * 非阻塞连接上「循环读到空」，而这里缓冲空就无限等完成包 ⇒ worker 被占住，
     * 后续请求全部排队超时。必须尊重 fcntl 记录的 O_NONBLOCK（见 fcntl 处
     * g_nonblock 表）—— 这是「垫片内部模拟 epoll」不该改变的外部语义。 */
    int nonblock = 0;
    AcquireSRWLockShared(&g_nb_lk);
    if (fd < g_nonblock_cap) nonblock = g_nonblock[fd];
    ReleaseSRWLockShared(&g_nb_lk);

    for (;;) {
        if (c->roff < c->rlen) {
            int avail = c->rlen - c->roff;
            int k = (avail > (int)n) ? (int)n : avail;
            memcpy(buf, c->rbuf + c->roff, (size_t)k);
            if (!peek) {
                c->roff += k;
                if (c->roff == c->rlen) {
                    c->roff = c->rlen = 0;
                    px_io_post_read_locked(c);           /* 吃空才补投（背压） */
                }
            }
            ReleaseSRWLockExclusive(&g_io_lk);
            return k;
        }
        if (c->eof)  { ReleaseSRWLockExclusive(&g_io_lk); return 0; }
        if (c->rerr) { int e = c->errcode; ReleaseSRWLockExclusive(&g_io_lk); errno = e; return -1; }

        if (!c->rpend) px_io_post_read_locked(c);
        if (c->rerr) { int e = c->errcode; ReleaseSRWLockExclusive(&g_io_lk); errno = e; return -1; }
        ReleaseSRWLockExclusive(&g_io_lk);

        if (nonblock) {
            /* 非阻塞：先不等待地排一次完成包；仍无数据 ⇒ EWOULDBLOCK（POSIX 口径） */
            if (px_io_reap(0) < 0) { errno = EIO; return -1; }
            AcquireSRWLockExclusive(&g_io_lk);
            c = px_io_lookup_locked(fd);
            if (!c) { ReleaseSRWLockExclusive(&g_io_lk); return -2; }
            if (c->roff >= c->rlen && !c->eof && !c->rerr) {
                ReleaseSRWLockExclusive(&g_io_lk);
                errno = EWOULDBLOCK;
                return -1;
            }
            continue;
        }

        /* 等一个完成包（切片 200ms，便于尊重超时） */
        int slice = 200;
        if (deadline) {
            ULONGLONG now = GetTickCount64();
            if (now >= deadline) { errno = EAGAIN; return -1; }
            ULONGLONG left = deadline - now;
            if (left < (ULONGLONG)slice) slice = (int)left;
        }
        if (px_io_reap(slice) < 0) { errno = EIO; return -1; }

        AcquireSRWLockExclusive(&g_io_lk);
        c = px_io_lookup_locked(fd);
        if (!c) { ReleaseSRWLockExclusive(&g_io_lk); return -2; }
    }
}

static void px_io_fd_detach(int fd) {
    AcquireSRWLockExclusive(&g_io_lk);
    px_io_conn *c = px_io_lookup_locked(fd);
    if (c) {
        c->dying = 1;
        c->events = 0;
        CancelIoEx((HANDLE)c->s, &c->rov);
        if (!c->rpend) px_io_unmap_locked(c);   /* 无在途读 → 直接还堆 */
    }
    ReleaseSRWLockExclusive(&g_io_lk);
}

/* 实例级：IOCP 后端的 epoll_wait。
 * 先在 ep 锁内把登记项抄到线程私有 scratch，释放 ep 锁后再取 io 锁判就绪
 * （锁序：绝不 ep → io 嵌套）。非 socket 条目退回 4 节的句柄探测。 */
typedef struct {
    int *fd;
    unsigned int *want;
    unsigned long long *dat;
    int *is_sock;
    int cap;
} px_io_scratch;
static __thread px_io_scratch t_ios;

static int px_io_scratch_need(int n) {
    if (t_ios.cap >= n) return 0;
    int nc = t_ios.cap > 0 ? t_ios.cap : PX_EP_MIN_ITEM;
    while (nc < n) nc *= 2;
    int *a = (int *)realloc(t_ios.fd, sizeof(int) * (size_t)nc);
    if (!a) return -1;
    t_ios.fd = a;
    unsigned int *b = (unsigned int *)realloc(t_ios.want, sizeof(unsigned int) * (size_t)nc);
    if (!b) return -1;
    t_ios.want = b;
    unsigned long long *cc = (unsigned long long *)realloc(t_ios.dat, sizeof(unsigned long long) * (size_t)nc);
    if (!cc) return -1;
    t_ios.dat = cc;
    int *d = (int *)realloc(t_ios.is_sock, sizeof(int) * (size_t)nc);
    if (!d) return -1;
    t_ios.is_sock = d;
    t_ios.cap = nc;
    return 0;
}

static int px_ep_iocp_wait(int epfd, struct epoll_event *evs, int maxev, int timeout_ms) {
    if (!evs || maxev <= 0) { errno = EINVAL; return -1; }
    int infinite = (timeout_ms < 0);
    ULONGLONG deadline = GetTickCount64() + (ULONGLONG)timeout_ms;

    for (;;) {
        /* ① ep 锁内抄表 */
        px_ep_lock();
        px_ep_inst *ep = px_ep_get_locked(epfd);
        if (!ep) { px_ep_unlock(); errno = EBADF; return -1; }
        int need = ep->nused > 0 ? ep->nused : 1;
        px_ep_unlock();
        if (px_io_scratch_need(need) != 0) { errno = ENOMEM; return -1; }

        px_ep_lock();
        ep = px_ep_get_locked(epfd);
        if (!ep) { px_ep_unlock(); errno = EBADF; return -1; }
        int nc = 0;
        for (int i = 0; i < ep->cap; i++) {
            if (!ep->it[i].used) continue;
            t_ios.fd[nc]      = ep->it[i].fd;
            t_ios.want[nc]    = ep->it[i].events;
            t_ios.dat[nc]     = ep->it[i].u64;
            t_ios.is_sock[nc] = ep->it[i].is_sock;
            nc++;
        }
        px_ep_unlock();

        /* ② io 锁内判 socket 就绪（LT） */
        int out = 0;
        AcquireSRWLockExclusive(&g_io_lk);
        for (int k = 0; k < nc && out < maxev; k++) {
            if (!t_ios.is_sock[k]) continue;
            px_io_conn *c = px_io_lookup_locked(t_ios.fd[k]);
            if (!c) continue;               /* 已 detach：不再报事件（close 语义） */
            unsigned int want = t_ios.want[k];
            unsigned int got = 0;
            if (c->is_listen) {
                /* 监听套接字：B2a 用 WSAPoll(0ms) 探测（无 AcceptEx，见 attach 处注释） */
                WSAPOLLFD pf;
                pf.fd = c->s;
                pf.events = (short)((want & (EPOLLIN | EPOLLRDHUP)) ? POLLIN : 0);
                pf.revents = 0;
                int pr = WSAPoll(&pf, 1, 0);
                if (pr > 0) {
                    if (pf.revents & (POLLIN | POLLRDNORM)) got |= EPOLLIN;
                    if (pf.revents & POLLERR)  got |= EPOLLERR;
                    if (pf.revents & POLLHUP)  got |= EPOLLHUP;
                }
                if (!got) continue;
                evs[out].events   = got;
                evs[out].data.u64 = t_ios.dat[k];
                out++;
                continue;
            }
            if ((want & (EPOLLIN | EPOLLRDHUP)) &&
                (c->roff < c->rlen || c->eof || c->rerr)) {
                if (px_io_neg() && c->neg_reported && !c->eof && !c->rerr) {
                    /* 负控：故意「一次性置位」——长连接第二次读将永远等不到事件 */
                } else {
                    got |= EPOLLIN;
                    if (px_io_neg()) c->neg_reported = 1;
                }
            }
            if (c->eof)  got |= EPOLLHUP | EPOLLRDHUP;
            if (c->rerr) got |= EPOLLERR;
            if (want & EPOLLOUT) got |= EPOLLOUT;   /* send 走同步路径，恒可写 */
            if (!got) continue;
            evs[out].events   = got;
            evs[out].data.u64 = t_ios.dat[k];
            out++;
        }
        ReleaseSRWLockExclusive(&g_io_lk);

        /* ③ 非 socket 条目：退回句柄探测（管道/控制台/普通文件） */
        for (int k = 0; k < nc && out < maxev; k++) {
            if (t_ios.is_sock[k]) continue;
            unsigned int got = px_ep_probe_handle(t_ios.fd[k], t_ios.want[k]);
            if (!got) continue;
            evs[out].events   = got;
            evs[out].data.u64 = t_ios.dat[k];
            out++;
        }

        if (out > 0) return out;
        if (timeout_ms == 0) return 0;

        int slice = 200;
        if (!infinite) {
            ULONGLONG now = GetTickCount64();
            if (now >= deadline) return 0;
            ULONGLONG left = deadline - now;
            if (left < (ULONGLONG)slice) slice = (int)left;
        }
        if (px_io_reap(slice) < 0) { errno = EIO; return -1; }
    }
}

/* IOCP 后端的 epoll_ctl：ADD/MOD 走 attach（关联完成端口 + 投递首个读），
 * DEL **不 detach**（POSIX 上 DEL 之后 fd 仍可正常 recv；detach 只在 close 时做，
 * 否则缓冲里已读的数据会丢）。 */
static int px_ep_iocp_ctl(int epfd, int op, int fd, struct epoll_event *ev) {
    if (fd < 0) { errno = EBADF; return -1; }

    px_ep_lock();
    px_ep_inst *ep = px_ep_get_locked(epfd);
    if (!ep) { px_ep_unlock(); errno = EBADF; return -1; }
    int slot = -1;
    for (int i = 0; i < ep->cap; i++)
        if (ep->it[i].used && ep->it[i].fd == fd) { slot = i; break; }

    if (op == EPOLL_CTL_ADD) {
        if (slot >= 0) { px_ep_unlock(); errno = EEXIST; return -1; }
        for (int i = 0; i < ep->cap; i++)
            if (!ep->it[i].used) { slot = i; break; }
        if (slot < 0) {
            slot = ep->nused;
            if (!px_ep_reserve(ep, slot + 1)) {
                int lim = px_ep_item_limit();
                px_ep_unlock();
                errno = (ep->nused >= lim) ? ENOSPC : ENOMEM;
                return -1;
            }
        }
        ep->it[slot].used    = 1;
        ep->it[slot].fd      = fd;
        ep->it[slot].is_sock = px_is_sock(fd);
        ep->it[slot].events  = ev ? ev->events : 0;
        ep->it[slot].u64     = ev ? ev->data.u64 : 0;
        ep->nused++;
        int is_sock  = ep->it[slot].is_sock;
        unsigned int ne  = ep->it[slot].events;
        unsigned long long nu = ep->it[slot].u64;
        px_ep_unlock();

        if (is_sock) {
            AcquireSRWLockExclusive(&g_io_lk);
            int rc = px_io_attach_locked(fd, ne, nu);
            ReleaseSRWLockExclusive(&g_io_lk);
            if (rc != 0) {
                px_ep_lock();
                ep->it[slot].used = 0;
                if (ep->nused > 0) ep->nused--;
                px_ep_unlock();
                return -1;
            }
        }
        return 0;
    }
    if (op == EPOLL_CTL_MOD) {
        if (slot < 0) { px_ep_unlock(); errno = ENOENT; return -1; }
        ep->it[slot].events = ev ? ev->events : 0;
        ep->it[slot].u64    = ev ? ev->data.u64 : 0;
        unsigned int ne = ep->it[slot].events;
        unsigned long long nu = ep->it[slot].u64;
        int is_sock = ep->it[slot].is_sock;
        px_ep_unlock();
        if (is_sock) {
            AcquireSRWLockExclusive(&g_io_lk);
            px_io_attach_locked(fd, ne, nu);      /* 已存在 → 更新订阅 */
            ReleaseSRWLockExclusive(&g_io_lk);
        }
        return 0;
    }
    if (op == EPOLL_CTL_DEL) {
        if (slot < 0) { px_ep_unlock(); errno = ENOENT; return -1; }
        ep->it[slot].used = 0;
        if (ep->nused > 0) ep->nused--;
        px_ep_unlock();
        return 0;
    }
    px_ep_unlock();
    errno = EINVAL;
    return -1;
}

/* ---- 公开的 epoll_* —— 后端分派器（W38） ---- */
int epoll_create1(int flags) {
    int fd = px_ep_poll_create1(flags);
    if (fd < 0) return fd;
    if (px_io_mode_on()) {
        px_ep_lock();
        px_ep_inst *ep = px_ep_get_locked(fd);
        if (ep) ep->backend = 1;
        px_ep_unlock();
    }
    return fd;
}

int epoll_ctl(int epfd, int op, int fd, struct epoll_event *ev) {
    int backend = 0;
    px_ep_lock();
    px_ep_inst *ep = px_ep_get_locked(epfd);
    if (!ep) { px_ep_unlock(); errno = EBADF; return -1; }
    backend = ep->backend;
    px_ep_unlock();
    if (backend == 1) return px_ep_iocp_ctl(epfd, op, fd, ev);
    return px_ep_poll_ctl(epfd, op, fd, ev);
}

int epoll_wait(int epfd, struct epoll_event *evs, int maxev, int timeout_ms) {
    int backend = 0;
    px_ep_lock();
    px_ep_inst *ep = px_ep_get_locked(epfd);
    if (!ep) { px_ep_unlock(); errno = EBADF; return -1; }
    backend = ep->backend;
    px_ep_unlock();
    if (backend == 1) return px_ep_iocp_wait(epfd, evs, maxev, timeout_ms);
    return px_ep_poll_wait(epfd, evs, maxev, timeout_ms);
}

/* ============================================================
 * 5. 内存映射（【真实现】VirtualAlloc / CreateFileMapping）
 * ============================================================ */
#define PX_MAX_MAP 512
typedef struct { void *addr; size_t len; int kind; } px_map_ent;  /* 0=空闲 1=VirtualAlloc 2=MapViewOfFile */
static px_map_ent g_maps[PX_MAX_MAP];
static CRITICAL_SECTION g_maps_cs;
static volatile LONG g_maps_init = 0;

static void px_maps_lock(void) {
    if (InterlockedCompareExchange(&g_maps_init, 1, 0) == 0)
        InitializeCriticalSection(&g_maps_cs);
    while (g_maps_init != 1) Sleep(0);
    EnterCriticalSection(&g_maps_cs);
}
static void px_maps_unlock(void) { LeaveCriticalSection(&g_maps_cs); }

static DWORD px_prot_to_win(int prot) {
    int r = prot & PROT_READ, w = prot & PROT_WRITE, x = prot & PROT_EXEC;
    if (w) return x ? PAGE_EXECUTE_READWRITE : PAGE_READWRITE;
    if (x) return r ? PAGE_EXECUTE_READ : PAGE_EXECUTE;
    if (r) return PAGE_READONLY;
    return PAGE_NOACCESS;
}

void *mmap(void *addr, size_t len, int prot, int flags, int fd, off_t off) {
    if (len == 0) { errno = EINVAL; return MAP_FAILED; }
    void *p = NULL;
    int kind = 0;
    if (flags & MAP_ANONYMOUS) {
        p = VirtualAlloc(NULL, len, MEM_COMMIT | MEM_RESERVE, px_prot_to_win(prot));
        kind = 1;
    } else {
        HANDLE h = (HANDLE)_get_osfhandle(fd);
        if (h == INVALID_HANDLE_VALUE) { errno = EBADF; return MAP_FAILED; }
        DWORD wprot = (prot & PROT_WRITE) ? PAGE_READWRITE : PAGE_READONLY;
        HANDLE m = CreateFileMappingA(h, NULL, wprot,
                                      (DWORD)(((ULONGLONG)off + len) >> 32),
                                      (DWORD)(((ULONGLONG)off + len) & 0xFFFFFFFFULL), NULL);
        if (!m) { errno = EIO; return MAP_FAILED; }
        p = MapViewOfFile(m, (prot & PROT_WRITE) ? FILE_MAP_WRITE : FILE_MAP_READ,
                          (DWORD)((ULONGLONG)off >> 32),
                          (DWORD)((ULONGLONG)off & 0xFFFFFFFFULL), len);
        CloseHandle(m);
        kind = 2;
    }
    if (!p) { errno = ENOMEM; return MAP_FAILED; }
    px_maps_lock();
    for (int i = 0; i < PX_MAX_MAP; i++) {
        if (g_maps[i].kind == 0) {
            g_maps[i].addr = p; g_maps[i].len = len; g_maps[i].kind = kind;
            break;
        }
    }
    px_maps_unlock();
    return p;
}

int munmap(void *addr, size_t len) {
    int kind = 0;
    px_maps_lock();
    for (int i = 0; i < PX_MAX_MAP; i++) {
        if (g_maps[i].addr == addr) { kind = g_maps[i].kind; g_maps[i].kind = 0; break; }
    }
    px_maps_unlock();
    if (kind == 0) {
        /* 未登记（例如 mmap 表溢出）：按地址猜，VirtualQuery 判定 */
        MEMORY_BASIC_INFORMATION mbi;
        if (VirtualQuery(addr, &mbi, sizeof(mbi)) == 0) { errno = EINVAL; return -1; }
        if (mbi.Type == MEM_MAPPED) return UnmapViewOfFile(addr) ? 0 : -1;
    }
    if (kind == 2) return UnmapViewOfFile(addr) ? 0 : -1;
    return VirtualFree(addr, 0, MEM_RELEASE) ? 0 : -1;
}

int mprotect(void *addr, size_t len, int prot) {
    DWORD old = 0;
    if (!VirtualProtect(addr, len, px_prot_to_win(prot), &old)) { errno = EACCES; return -1; }
    return 0;
}
int mlock(const void *addr, size_t len) { (void)addr; (void)len; return 0; }   /* 无等价必要 */
int munlock(const void *addr, size_t len) { (void)addr; (void)len; return 0; }

/* ============================================================
 * 6. 文件（【真实现】）
 * ============================================================ */
ssize_t pread(int fd, void *buf, size_t n, off_t off) {
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    if (h == INVALID_HANDLE_VALUE) { errno = EBADF; return -1; }
    OVERLAPPED ov;
    DWORD got = 0;
    memset(&ov, 0, sizeof(ov));
    ov.Offset = (DWORD)((ULONGLONG)off & 0xFFFFFFFFULL);
    ov.OffsetHigh = (DWORD)((ULONGLONG)off >> 32);
    if (!ReadFile(h, buf, (DWORD)n, &got, &ov)) {
        DWORD e = GetLastError();
        if (e == ERROR_HANDLE_EOF) return 0;
        errno = EIO;
        return -1;
    }
    return (ssize_t)got;
}

ssize_t pwrite(int fd, const void *buf, size_t n, off_t off) {
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    if (h == INVALID_HANDLE_VALUE) { errno = EBADF; return -1; }
    OVERLAPPED ov;
    DWORD put = 0;
    memset(&ov, 0, sizeof(ov));
    ov.Offset = (DWORD)((ULONGLONG)off & 0xFFFFFFFFULL);
    ov.OffsetHigh = (DWORD)((ULONGLONG)off >> 32);
    if (!WriteFile(h, buf, (DWORD)n, &put, &ov)) { errno = EIO; return -1; }
    return (ssize_t)put;
}

int fsync(int fd)      { return _commit(fd) == 0 ? 0 : (errno = EIO, -1); }
int fdatasync(int fd)  { return _commit(fd) == 0 ? 0 : (errno = EIO, -1); }

int ftruncate(int fd, off_t len) {
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    if (h == INVALID_HANDLE_VALUE) { errno = EBADF; return -1; }
    if (len == 0 && _chsize_s(fd, 0) == 0) return 0;
    LARGE_INTEGER li;
    li.QuadPart = (LONGLONG)len;
    if (!SetFilePointerEx(h, li, NULL, FILE_BEGIN)) { errno = EIO; return -1; }
    if (!SetEndOfFile(h)) { errno = EIO; return -1; }
    return 0;
}

/* fcntl：只实现 F_GETFL / F_SETFL（O_NONBLOCK 走 FIONBIO）
 * W19 修正：原实现 `g_nonblock[PX_MAX_FD=4096]` **按 fd 值直接索引**（与 W18 的
 *   g_sock_used[4096] 同一类缺陷）。wine 的 SOCKET 是步长 8 的真句柄（64,72,…4096,4856），
 *   ⇒ 第 ~505 个并发套接字起 fd ≥ 4096：F_SETFL 返 EBADF（不置 O_NONBLOCK）、
 *   F_GETFL 也返 EBADF。后果：事件循环接管的高并发连接里，后一半**仍是阻塞 fd**，
 *   px_fd_nonblock 静默失败，TLS/续读路径的「EAGAIN 即重试」判断全部失准。
 *   修法：标志位表改**按需扩容**（fd 作下标，容量随 fd 翻倍；SRWLOCK 保护扩容，
 *   读路径只在锁内取一个字节）。`PX_NB_LEGACY=1` 还原旧行为（仅负控自证用）。
 * 定义已上移到文件前部（W38 的 IOCP recv 也要读这张表，见 4b 节）。 */
static volatile LONG g_nb_legacy = -1;

static int px_nb_legacy(void) {
    LONG v = g_nb_legacy;
    if (v >= 0) return (int)v;
    const char *e = getenv("PX_NB_LEGACY");
    LONG d = (e && e[0] && e[0] != '0') ? 1 : 0;
    if (InterlockedCompareExchange(&g_nb_legacy, d, -1) != -1) return (int)g_nb_legacy;
    return (int)d;
}

/* 保证容量 ≥ fd+1；调用方持写锁 */
static int px_nb_ensure(int fd) {
    if (fd < g_nonblock_cap) return 0;
    int ncap = g_nonblock_cap ? g_nonblock_cap : 4096;
    while (ncap <= fd) ncap *= 2;
    unsigned char *n = (unsigned char *)realloc(g_nonblock, (size_t)ncap);
    if (!n) return -1;
    memset(n + g_nonblock_cap, 0, (size_t)(ncap - g_nonblock_cap));
    g_nonblock = n;
    g_nonblock_cap = ncap;
    return 0;
}

int fcntl(int fd, int cmd, ...) {
    va_list ap;
    va_start(ap, cmd);
    int arg = va_arg(ap, int);
    va_end(ap);
    int legacy = px_nb_legacy();
    switch (cmd) {
    case F_GETFL:
        if (fd < 0 || (legacy && fd >= 4096)) { errno = EBADF; return -1; }
        {
            int nb = 0;
            AcquireSRWLockShared(&g_nb_lk);
            if (fd < g_nonblock_cap) nb = g_nonblock[fd];
            ReleaseSRWLockShared(&g_nb_lk);
            return nb ? O_NONBLOCK : 0;
        }
    case F_SETFL: {
        if (fd < 0 || (legacy && fd >= 4096)) { errno = EBADF; return -1; }
        int nb = (arg & O_NONBLOCK) ? 1 : 0;
        int ok = 0;
        AcquireSRWLockExclusive(&g_nb_lk);
        if (fd < g_nonblock_cap || px_nb_ensure(fd) == 0) { g_nonblock[fd] = (unsigned char)nb; ok = 1; }
        ReleaseSRWLockExclusive(&g_nb_lk);
        if (!ok) { errno = ENOMEM; return -1; }
        if (px_is_sock(fd)) {
            u_long mode = nb ? 1 : 0;
            if (ioctlsocket((SOCKET)(INT_PTR)fd, FIONBIO, &mode) != 0) {
                errno = px_wsa_to_errno(WSAGetLastError());
                return -1;
            }
        }
        return 0;
    }
    default:
        px_win_shim_warn("fcntl", "仅实现 F_GETFL/F_SETFL；其他命令（F_SETLK 等）请改用 flock");
        errno = ENOSYS;
        return -1;
    }
}

/* flock：【真实现】LockFileEx（进程退出即释放，语义与 flock(2) 一致） */
int flock(int fd, int op) {
    /* 负控开关（W12）：令 flock 恒成功 ⇒ 双实例互斥判据**必须变红**。
     * 只用于判据自检：如果关掉锁还是绿的，说明用例根本没在测互斥。 */
    {
        static int nop = -1;
        if (nop < 0) {
            const char *v = getenv("PX_WIN_LOCK_NOP");
            nop = (v && v[0] && v[0] != '0') ? 1 : 0;
        }
        if (nop) return 0;
    }
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    if (h == INVALID_HANDLE_VALUE) { errno = EBADF; return -1; }
    OVERLAPPED ov;
    memset(&ov, 0, sizeof(ov));
    if (op & LOCK_UN) {
        if (!UnlockFileEx(h, 0, 0xFFFFFFFF, 0xFFFFFFFF, &ov)) { errno = EIO; return -1; }
        return 0;
    }
    DWORD flags = 0;
    if (op & LOCK_EX) flags |= LOCKFILE_EXCLUSIVE_LOCK;
    if (op & LOCK_NB) flags |= LOCKFILE_FAIL_IMMEDIATELY;
    if (!LockFileEx(h, flags, 0, 0xFFFFFFFF, 0xFFFFFFFF, &ov)) {
        DWORD e = GetLastError();
        errno = (e == ERROR_LOCK_VIOLATION) ? EAGAIN : EIO;
        return -1;
    }
    return 0;
}

int lstat(const char *path, struct stat *st) {
    if (!path || !st) { errno = EINVAL; return -1; }
    memset(st, 0, sizeof(*st));
    WIN32_FILE_ATTRIBUTE_DATA fad;
    wchar_t *w = px_win_path_w(path);          /* W11：UTF-8 → 宽路径 */
    if (!w) return -1;
    BOOL got = GetFileAttributesExW(w, GetFileExInfoStandard, &fad);
    DWORD gle = got ? 0 : GetLastError();
    free(w);
    if (!got) {
        errno = (gle == ERROR_FILE_NOT_FOUND || gle == ERROR_PATH_NOT_FOUND) ? ENOENT : EACCES;
        return -1;
    }
    DWORD attr = fad.dwFileAttributes;
    if (attr & FILE_ATTRIBUTE_DIRECTORY) st->st_mode = _S_IFDIR | 0755;
    else st->st_mode = _S_IFREG | 0644;
    if (attr & FILE_ATTRIBUTE_REPARSE_POINT) st->st_mode = S_IFLNK | 0777;
    st->st_size = ((long long)fad.nFileSizeHigh << 32) | fad.nFileSizeLow;
    {
        ULARGE_INTEGER u;
        u.LowPart = fad.ftLastWriteTime.dwLowDateTime;
        u.HighPart = fad.ftLastWriteTime.dwHighDateTime;
        st->st_mtime = (time_t)((u.QuadPart - 116444736000000000ULL) / 10000000ULL);
        u.LowPart = fad.ftLastAccessTime.dwLowDateTime;
        u.HighPart = fad.ftLastAccessTime.dwHighDateTime;
        st->st_atime = (time_t)((u.QuadPart - 116444736000000000ULL) / 10000000ULL);
        u.LowPart = fad.ftCreationTime.dwLowDateTime;
        u.HighPart = fad.ftCreationTime.dwHighDateTime;
        st->st_ctime = (time_t)((u.QuadPart - 116444736000000000ULL) / 10000000ULL);
    }
    if (st->st_mode & _S_IFDIR) st->st_nlink = 1;
    return 0;
}

/* readlink：/proc/self/exe 特判 → 当前 exe 绝对路径（【真实现】）
 * 其余符号链接：解析 reparse point（Win10+），失败返回 EINVAL。 */
ssize_t readlink(const char *path, char *buf, size_t n) {
    if (!path || !buf || n == 0) { errno = EINVAL; return -1; }
    if (strcmp(path, "/proc/self/exe") == 0 || strcmp(path, "/proc/curproc/exe") == 0) {
        wchar_t wtmp[4096];
        DWORD wlen = GetModuleFileNameW(NULL, wtmp, 4096);
        if (wlen == 0 || wlen >= 4096) { errno = ENOENT; return -1; }
        char *u8 = px_win_norm_back(wtmp);     /* W11：宽 → UTF-8，斜杠统一 '/' */
        if (!u8) { errno = ENOENT; return -1; }
        size_t total = strlen(u8);
        size_t c = (total < n) ? total : n;
        memcpy(buf, u8, c);
        free(u8);
        return (ssize_t)c;
    }
    wchar_t *wp = px_win_path_w(path);
    if (!wp) return -1;
    HANDLE h = CreateFileW(wp, 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, NULL);
    free(wp);
    if (h == INVALID_HANDLE_VALUE) { errno = ENOENT; return -1; }
    wchar_t wtarget[4096];
    DWORD gotw = GetFinalPathNameByHandleW(h, wtarget, 4096, FILE_NAME_NORMALIZED);
    CloseHandle(h);
    if (gotw == 0 || gotw >= 4096) { errno = EINVAL; return -1; }
    char *target = px_win_norm_back(wtarget);  /* 去 \\?\ + 反斜杠转 '/' */
    if (!target) { errno = EINVAL; return -1; }
    const char *p = target;
    size_t len = strlen(p);
    size_t c = (len < n) ? len : n;
    memcpy(buf, p, c);
    free(target);
    return (ssize_t)c;
}

int symlink(const char *target, const char *linkpath) {
    DWORD flags = 0;
    struct stat st;
    wchar_t *wt = px_win_u8_to_w(target);        /* 目标不绝对化：保持相对链接语义 */
    wchar_t *wl = px_win_path_w(linkpath);
    if (wt && lstat(target, &st) == 0 && (st.st_mode & _S_IFMT) == _S_IFDIR)
        flags = SYMBOLIC_LINK_FLAG_DIRECTORY;
    BOOL ok = (wt && wl) ? CreateSymbolicLinkW(wl, wt, flags) : FALSE;
    DWORD e = ok ? 0 : GetLastError();
    free(wt); free(wl);
    if (ok) return 0;
    errno = (e == ERROR_PRIVILEGE_NOT_HELD) ? EACCES : EIO;
    return -1;
}

char *realpath(const char *path, char *resolved) {
    wchar_t *w = px_win_path_w(path);
    if (!w) return NULL;
    char *tmp = px_win_norm_back(w);             /* 去 \\?\、'\\' → '/'，与 Linux 输出同形 */
    free(w);
    if (!tmp) { errno = ENOENT; return NULL; }
    if (resolved) { strcpy(resolved, tmp); free(tmp); return resolved; }
    return tmp;
}

char *mkdtemp(char *tmpl) {
    if (!tmpl) { errno = EINVAL; return NULL; }
    size_t len = strlen(tmpl);
    if (len < 6 || strcmp(tmpl + len - 6, "XXXXXX") != 0) { errno = EINVAL; return NULL; }
    static const char cs[] = "abcdefghijklmnopqrstuvwxyz0123456789";
    for (int attempt = 0; attempt < 100; attempt++) {
        for (int i = 0; i < 6; i++)
            tmpl[len - 6 + i] = cs[rand() % (sizeof(cs) - 1)];
        if (px_win_mkdir(tmpl, 0700) == 0) return tmpl;
        if (errno != EEXIST) return NULL;
    }
    errno = EEXIST;
    return NULL;
}

int pipe(int fds[2]) {
    return _pipe(fds, 65536, _O_BINARY);
}

ssize_t getline(char **lineptr, size_t *n, FILE *fp) {
    if (!lineptr || !n || !fp) { errno = EINVAL; return -1; }
    if (!*lineptr || *n == 0) {
        *n = 256;
        *lineptr = (char *)malloc(*n);
        if (!*lineptr) { errno = ENOMEM; return -1; }
    }
    size_t i = 0;
    int c;
    while ((c = fgetc(fp)) != EOF) {
        if (i + 1 >= *n) {
            size_t nn = *n * 2;
            char *p = (char *)realloc(*lineptr, nn);
            if (!p) { errno = ENOMEM; return -1; }
            *lineptr = p; *n = nn;
        }
        (*lineptr)[i++] = (char)c;
        if (c == '\n') break;
    }
    if (i == 0 && c == EOF) return -1;
    (*lineptr)[i] = '\0';
    return (ssize_t)i;
}

/* strcasestr：BSD 扩展，Windows 无。O(n*m) 朴素实现（调用点都是短串）。 */
char *strcasestr(const char *hay, const char *needle) {
    if (!hay || !needle) return NULL;
    if (!*needle) return (char *)hay;
    for (const char *h = hay; *h; h++) {
        const char *a = h, *b = needle;
        while (*a && *b && tolower((unsigned char)*a) == tolower((unsigned char)*b)) { a++; b++; }
        if (!*b) return (char *)h;
    }
    return NULL;
}

/* dprintf：向 fd 直接格式化输出（先拼字符串再一次 write，避免多次系统调用交错） */
int dprintf(int fd, const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    char *buf = NULL;
    int n = vasprintf(&buf, fmt, ap);
    va_end(ap);
    if (n < 0 || !buf) return -1;
    int off = 0;
    while (off < n) {
        int w = _write(fd, buf + off, (unsigned)(n - off));
        if (w <= 0) { free(buf); return -1; }
        off += w;
    }
    free(buf);
    return n;
}

char *strndup(const char *s, size_t n) {
    if (!s) return NULL;
    size_t l = 0;
    while (l < n && s[l]) l++;
    char *p = (char *)malloc(l + 1);
    if (!p) return NULL;
    memcpy(p, s, l);
    p[l] = '\0';
    return p;
}

int vasprintf(char **out, const char *fmt, va_list ap) {
    if (!out || !fmt) return -1;
    va_list ap2;
    va_copy(ap2, ap);
    int need = _vscprintf(fmt, ap2);
    va_end(ap2);
    if (need < 0) return -1;
    char *p = (char *)malloc((size_t)need + 1);
    if (!p) return -1;
    int got = vsnprintf(p, (size_t)need + 1, fmt, ap);
    if (got < 0) { free(p); return -1; }
    *out = p;
    return got;
}

int asprintf(char **out, const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    int rc = vasprintf(out, fmt, ap);
    va_end(ap);
    return rc;
}

char *dirname(char *path) {
    if (!path || !*path) return (char *)".";
    static char buf[MAX_PATH * 4];
    strncpy(buf, path, sizeof(buf) - 1);
    buf[sizeof(buf) - 1] = '\0';
    size_t l = strlen(buf);
    while (l > 1 && (buf[l - 1] == '/' || buf[l - 1] == '\\')) buf[--l] = '\0';
    while (l > 0 && buf[l - 1] != '/' && buf[l - 1] != '\\') buf[--l] = '\0';
    if (l == 0) return (char *)".";
    while (l > 1 && (buf[l - 1] == '/' || buf[l - 1] == '\\')) buf[--l] = '\0';
    return buf;
}

char *basename(char *path) {
    if (!path || !*path) return (char *)".";
    size_t l = strlen(path);
    while (l > 1 && (path[l - 1] == '/' || path[l - 1] == '\\')) l--;
    size_t start = l;
    while (start > 0 && path[start - 1] != '/' && path[start - 1] != '\\') start--;
    static char buf[MAX_PATH * 4];
    size_t n = l - start;
    if (n >= sizeof(buf)) n = sizeof(buf) - 1;
    memcpy(buf, path + start, n);
    buf[n] = '\0';
    return buf;
}

int chown(const char *path, int uid, int gid) { (void)path; (void)uid; (void)gid; return 0; }

/* fchmod：【部分实现】Windows 安全模型没有 POSIX 权限位，且 SetFileAttributes
 * 需要**路径**（fd 拿不到）。这里直接成功返回、不做任何事 —— 与 Python 的
 * os.chmod 在 Windows 上只支持 S_IWRITE 的思路一致；要动只读位请用 chmod(路径)。 */
int fchmod(int fd, mode_t mode) {
    (void)fd; (void)mode;
    return 0;
}

/* open：【真实现】强制 O_BINARY，使字节语义与 Linux open(2) 一致。
 * 支持 2 参（无 O_CREAT）与 3 参（带 mode）两种调用。 */
int px_win_open(const char *path, int flags, ...) {
    int mode = 0;
    if (flags & O_CREAT) {
        va_list ap;
        va_start(ap, flags);
        mode = va_arg(ap, int);
        va_end(ap);
    }
    wchar_t *w = px_win_path_w(path);          /* W11：UTF-8 → 绝对宽路径 */
    if (!w) return -1;
    int fd = _wopen(w, flags | _O_BINARY, mode);
    free(w);
    return fd;
}

/* fopen：【真实现】在 mode 串里补 'b'（除非已显式给 b/t）。 */
FILE *px_win_fopen(const char *path, const char *mode) {
    if (!path || !mode) { errno = EINVAL; return NULL; }
    char m[16];
    size_t i = 0;
    for (; mode[i] && i < 8; i++) m[i] = mode[i];
    m[i] = '\0';
    if (!strchr(m, 'b') && !strchr(m, 't')) {
        size_t l = strlen(m);
        if (l < sizeof(m) - 1) { m[l] = 'b'; m[l + 1] = '\0'; }
    }
    wchar_t *w = px_win_path_w(path);
    if (!w) return NULL;
    /* mode 串也是宽字符：_wfopen 的第二个参数是 const wchar_t*（此前直接传 char*
     * 会读越界/错指针，实测返回 EINVAL=22 —— W11 修） */
    wchar_t wm[16];
    size_t j = 0;
    for (; m[j] && j < sizeof(wm) / sizeof(wm[0]) - 1; j++) wm[j] = (wchar_t)(unsigned char)m[j];
    wm[j] = 0;
    FILE *fp = _wfopen(w, wm);
    free(w);
    return fp;
}

int link(const char *oldp, const char *newp) {
    wchar_t *a = px_win_path_w(oldp);
    wchar_t *b = px_win_path_w(newp);
    BOOL ok = (a && b) ? CreateHardLinkW(b, a, NULL) : FALSE;
    DWORD e = ok ? 0 : GetLastError();
    free(a); free(b);
    if (ok) return 0;
    errno = (e == ERROR_ALREADY_EXISTS) ? EEXIST
          : (e == ERROR_FILE_NOT_FOUND || e == ERROR_PATH_NOT_FOUND) ? ENOENT : EIO;
    return -1;
}

int utimes(const char *path, const struct timeval tv[2]) {
    if (!path) { errno = EINVAL; return -1; }
    wchar_t *w = px_win_path_w(path);
    if (!w) return -1;
    HANDLE h = CreateFileW(w, FILE_WRITE_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE,
                           NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    free(w);
    if (h == INVALID_HANDLE_VALUE) { errno = ENOENT; return -1; }
    /* 对齐 utimes(2)：两个时间戳按实参写（此前忽略实参、恒写当前时间） */
    time_t at = tv ? tv[0].tv_sec : time(NULL);
    time_t mt = tv ? tv[1].tv_sec : time(NULL);
    FILETIME fa, fm;
    ULARGE_INTEGER ua, um;
    ua.QuadPart = (ULONGLONG)at * 10000000ULL + 116444736000000000ULL;
    um.QuadPart = (ULONGLONG)mt * 10000000ULL + 116444736000000000ULL;
    fa.dwLowDateTime = ua.LowPart;  fa.dwHighDateTime = ua.HighPart;
    fm.dwLowDateTime = um.LowPart;  fm.dwHighDateTime = um.HighPart;
    BOOL ok = SetFileTime(h, NULL, &fa, &fm);
    CloseHandle(h);
    if (!ok) { errno = EIO; return -1; }
    return 0;
}

/* ============================================================
 * 7. 时间（【真实现】）
 * ============================================================ */
struct tm *gmtime_r(const time_t *t, struct tm *out) {
    if (!t || !out) return NULL;
    return (gmtime_s(out, t) == 0) ? out : NULL;
}
struct tm *localtime_r(const time_t *t, struct tm *out) {
    if (!t || !out) return NULL;
    return (localtime_s(out, t) == 0) ? out : NULL;
}
time_t timegm(struct tm *tm) {
    if (!tm) return (time_t)-1;
    return _mkgmtime(tm);
}

/* strptime：【部分实现】
 * 说明：Windows 无 strptime，POSIX 语义又很宽；这里覆盖 runtime 用到的
 * 常见组合（%Y %y %m %d %H %M %S %j %p %F %T %e 与字面量）。
 * 未识别的转换符返回 NULL（调用方按「解析失败」处理，不静默给错值）。 */
char *strptime(const char *s, const char *fmt, struct tm *tm) {
    if (!s || !fmt || !tm) { errno = EINVAL; return NULL; }
    const char *p = s;
    for (const char *f = fmt; *f; f++) {
        if (*f != '%') {
            if (*f == ' ') { while (*p == ' ' || *p == '\t') p++; continue; }
            if (*p != *f) return NULL;
            p++;
            continue;
        }
        f++;
        char spec = *f;
        if (spec == '\0') return NULL;
        int v = 0, digits = 0;
        switch (spec) {
        case 'Y':
            while (*p >= '0' && *p <= '9' && digits < 4) { v = v * 10 + (*p - '0'); p++; digits++; }
            if (!digits) return NULL;
            tm->tm_year = v - 1900;
            break;
        case 'y':
            while (*p >= '0' && *p <= '9' && digits < 2) { v = v * 10 + (*p - '0'); p++; digits++; }
            if (!digits) return NULL;
            tm->tm_year = (v < 69 ? 2000 + v : 1900 + v) - 1900;
            break;
        case 'm':
            while (*p >= '0' && *p <= '9' && digits < 2) { v = v * 10 + (*p - '0'); p++; digits++; }
            if (!digits) return NULL;
            tm->tm_mon = v - 1;
            break;
        case 'd': case 'e':
            while (*p == ' ') p++;
            while (*p >= '0' && *p <= '9' && digits < 2) { v = v * 10 + (*p - '0'); p++; digits++; }
            if (!digits) return NULL;
            tm->tm_mday = v;
            break;
        case 'H':
            while (*p >= '0' && *p <= '9' && digits < 2) { v = v * 10 + (*p - '0'); p++; digits++; }
            if (!digits) return NULL;
            tm->tm_hour = v;
            break;
        case 'M':
            while (*p >= '0' && *p <= '9' && digits < 2) { v = v * 10 + (*p - '0'); p++; digits++; }
            if (!digits) return NULL;
            tm->tm_min = v;
            break;
        case 'S':
            while (*p >= '0' && *p <= '9' && digits < 2) { v = v * 10 + (*p - '0'); p++; digits++; }
            if (!digits) return NULL;
            tm->tm_sec = v;
            break;
        case 'j':
            while (*p >= '0' && *p <= '9' && digits < 3) { v = v * 10 + (*p - '0'); p++; digits++; }
            if (!digits) return NULL;
            tm->tm_yday = v - 1;
            break;
        case 'p':
            if ((p[0] == 'A' || p[0] == 'P') && (p[1] == 'M' || p[1] == 'm')) {
                if (p[0] == 'P' && tm->tm_hour < 12) tm->tm_hour += 12;
                if (p[0] == 'A' && tm->tm_hour == 12) tm->tm_hour = 0;
                p += 2;
            } else return NULL;
            break;
        case 'F': {
            char *r = strptime(p, "%Y-%m-%d", tm);
            if (!r) return NULL;
            p = r;
            break;
        }
        case 'T': {
            char *r = strptime(p, "%H:%M:%S", tm);
            if (!r) return NULL;
            p = r;
            break;
        }
        case '%':
            if (*p != '%') return NULL;
            p++;
            break;
        default:
            return NULL;   /* 未支持的转换符：判失败，不猜 */
        }
    }
    return (char *)p;
}

char *asctime_r(const struct tm *tm, char *buf) {
    if (!tm || !buf) return NULL;
    static const char *wd[] = {"Sun","Mon","Tue","Wed","Thu","Fri","Sat"};
    static const char *mo[] = {"Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"};
    sprintf(buf, "%s %s %2d %02d:%02d:%02d %d\n",
            wd[(tm->tm_wday % 7 + 7) % 7], mo[(tm->tm_mon % 12 + 12) % 12],
            tm->tm_mday, tm->tm_hour, tm->tm_min, tm->tm_sec, tm->tm_year + 1900);
    return buf;
}
char *ctime_r(const time_t *t, char *buf) {
    struct tm tm;
    if (!t || !buf || !localtime_r(t, &tm)) return NULL;
    return asctime_r(&tm, buf);
}

/* ============================================================
 * 8. 信号（【显式桩】）
 * ============================================================ */
int sigemptyset(sigset_t *s) { if (s) { s->__bits[0] = 0; s->__bits[1] = 0; } return 0; }
int sigfillset(sigset_t *s)  { if (s) { s->__bits[0] = ~0UL; s->__bits[1] = ~0UL; } return 0; }
int sigaddset(sigset_t *s, int sig) {
    if (!s || sig < 0 || sig > 63) { errno = EINVAL; return -1; }
    s->__bits[sig / (8 * sizeof(px_sigword))] |= (1UL << (sig % (8 * sizeof(px_sigword))));
    return 0;
}
int sigdelset(sigset_t *s, int sig) {
    if (!s || sig < 0 || sig > 63) { errno = EINVAL; return -1; }
    s->__bits[sig / (8 * sizeof(px_sigword))] &= ~(1UL << (sig % (8 * sizeof(px_sigword))));
    return 0;
}
int sigismember(const sigset_t *s, int sig) {
    if (!s || sig < 0 || sig > 63) { errno = EINVAL; return -1; }
    return (s->__bits[sig / (8 * sizeof(px_sigword))] >> (sig % (8 * sizeof(px_sigword)))) & 1UL;
}
/* 【部分实现】sigaction：把 SIGINT/SIGBREAK/SIGTERM 挂到
 * SetConsoleCtrlHandler（Windows 唯一能「接住」外部中断的入口）；
 * 其余信号（SIGALRM/SIGUSR1…）没有投递通道，接受注册但永不触发。
 * ⇒ 并发 GC 的 STW（靠 SIGRTMIN 停线程）仍不可用，runtime 走单线程回收。 */
static void (*g_px_sig_handlers[64])(int);

static BOOL WINAPI px_win_ctrl_handler(DWORD type) {
    int sig = -1;
    switch (type) {
    case CTRL_C_EVENT:        sig = SIGINT;  break;
    case CTRL_BREAK_EVENT:    sig = SIGBREAK; break;
    case CTRL_CLOSE_EVENT:
    case CTRL_LOGOFF_EVENT:
    case CTRL_SHUTDOWN_EVENT: sig = SIGTERM; break;
    default: return FALSE;
    }
    void (*h)(int) = (sig >= 0 && sig < 64) ? g_px_sig_handlers[sig] : NULL;
    if (!h) return FALSE;                 /* 未注册：走默认（终止） */
    if (h == SIG_IGN) return TRUE;        /* 忽略：拦下，不终止 */
    if (h == SIG_DFL) { ExitProcess((UINT)1); return TRUE; }
    h(sig);
    return TRUE;
}

int sigaction(int sig, const struct sigaction *act, struct sigaction *old) {
    /* W19 修正：原表 `g_px_sig_handlers[8]` 按信号号索引 ⇒ SIGTERM(15)/SIGBREAK(21)
     *   一律落在「不登记」分支，文档里「SIGINT/SIGBREAK/SIGTERM → SetConsoleCtrlHandler
     *   真接住」实际只有 SIGINT 成立。现按 0..63 登记；只有这三个有投递通道。 */
    if (sig < 0 || sig > 63) {
        px_win_shim_warn("sigaction", "信号号超出 0..63");
        errno = EINVAL;
        return -1;
    }
    if (!(sig == SIGINT || sig == SIGTERM || sig == SIGBREAK))
        px_win_shim_note("sigaction", "该信号在 Windows 上无投递通道（接受注册但永不触发）");
    if (old) old->sa_handler = g_px_sig_handlers[sig];
    if (act) {
        g_px_sig_handlers[sig] = act->sa_handler;
        SetConsoleCtrlHandler(px_win_ctrl_handler, TRUE);
    }
    return 0;
}
int sigprocmask(int how, const sigset_t *set, sigset_t *old) {
    (void)how; (void)set;
    if (old) sigemptyset(old);   /* 视作「原本全不屏蔽」：软屏蔽层在 Windows 上是空操作 */
    return 0;
}
int sigaltstack(const stack_t *ss, stack_t *old) {
    (void)ss;
    if (old) { old->ss_sp = NULL; old->ss_flags = 0; old->ss_size = 0; }
    errno = ENOSYS;
    return -1;
}
int sigsuspend(const sigset_t *mask) { (void)mask; errno = ENOSYS; return -1; }
/* raise() 由 mingw 的 signal.h 提供（ANSI），此处不重复定义 */
static int px_proc_kill(pid_t pid, int sig);   /* 定义见第 9 节（进程） */

int kill(int pid, int sig) { return px_proc_kill((pid_t)pid, sig); }

/* 【真实现】getcontext：RtlCaptureContext 拿到完整 CONTEXT，按 glibc x86_64
 * 的 REG_* 顺序填进 gregs[]（gc 的保守扫描只读 RSP/RBP/RIP 与通用寄存器）。
 * setcontext/swapcontext 仍不可实现（Windows 无换栈恢复语义）⇒ 显式桩。 */
int getcontext(ucontext_t *uc) {
    if (!uc) { errno = EINVAL; return -1; }
    memset(uc, 0, sizeof(*uc));
    CONTEXT c;
    RtlCaptureContext(&c);
    uc->uc_mcontext.gregs[REG_R8]  = (greg_t)c.R8;
    uc->uc_mcontext.gregs[REG_R9]  = (greg_t)c.R9;
    uc->uc_mcontext.gregs[REG_R10] = (greg_t)c.R10;
    uc->uc_mcontext.gregs[REG_R11] = (greg_t)c.R11;
    uc->uc_mcontext.gregs[REG_R12] = (greg_t)c.R12;
    uc->uc_mcontext.gregs[REG_R13] = (greg_t)c.R13;
    uc->uc_mcontext.gregs[REG_R14] = (greg_t)c.R14;
    uc->uc_mcontext.gregs[REG_R15] = (greg_t)c.R15;
    uc->uc_mcontext.gregs[REG_RDI] = (greg_t)c.Rdi;
    uc->uc_mcontext.gregs[REG_RSI] = (greg_t)c.Rsi;
    uc->uc_mcontext.gregs[REG_RBP] = (greg_t)c.Rbp;
    uc->uc_mcontext.gregs[REG_RBX] = (greg_t)c.Rbx;
    uc->uc_mcontext.gregs[REG_RDX] = (greg_t)c.Rdx;
    uc->uc_mcontext.gregs[REG_RAX] = (greg_t)c.Rax;
    uc->uc_mcontext.gregs[REG_RCX] = (greg_t)c.Rcx;
    uc->uc_mcontext.gregs[REG_RSP] = (greg_t)c.Rsp;
    uc->uc_mcontext.gregs[REG_RIP] = (greg_t)c.Rip;
    uc->uc_mcontext.gregs[REG_EFL] = (greg_t)c.EFlags;
    return 0;
}
int setcontext(const ucontext_t *uc) { (void)uc; errno = ENOSYS; return -1; }
int swapcontext(ucontext_t *o, const ucontext_t *n) { (void)o; (void)n; errno = ENOSYS; return -1; }

/* 【真实现】pthread_getattr_np：当前线程可从 TEB 读到真实栈界（StackBase/
 * StackLimit）；其他线程的 TEB 不可达 ⇒ 返回 -1，调用方跳过其栈扫描。 */
int pthread_getattr_np(pthread_t tid, pthread_attr_t *attr) {
    if (!attr) { errno = EINVAL; return -1; }
    if (!pthread_equal(tid, pthread_self())) {
        px_win_shim_note("pthread_getattr_np", "只能查当前线程栈界（其他线程 TEB 不可达）⇒ 跳过该线程栈扫描");
        errno = ENOSYS;
        return -1;
    }
    NT_TIB *tib = (NT_TIB *)NtCurrentTeb();
    size_t size = (size_t)((char *)tib->StackBase - (char *)tib->StackLimit);
    if (pthread_attr_init(attr) != 0) { errno = ENOMEM; return -1; }
    pthread_attr_setstack(attr, (void *)tib->StackLimit, size);
    return 0;
}

/* ============================================================
 * 9. 进程（【显式桩】D 层）
 * ============================================================ */
/* ============================================================
 * 9. 进程（【真实现】CreateProcess；fork 无等价物 ⇒ 显式桩）
 * ------------------------------------------------------------
 * POSIX spawn → Win32 的对应关系：
 *   file_actions adddup2(fd,0/1/2) → STARTUPINFO.hStd{Input,Output,Error}
 *   file_actions addopen           → CreateFileA（可继承句柄）
 *   file_actions addclose          → 由 PROC_THREAD_ATTRIBUTE_HANDLE_LIST
 *                                    只放行三个标准句柄（其余一律不继承）
 *   file_actions addchdir_np       → CreateProcess 的 lpCurrentDirectory
 *   attr setpgroup/flags           → CREATE_NEW_PROCESS_GROUP
 *   envp                           → "K=V\0K=V\0\0" 环境块
 * fork 要复制地址空间，Windows 无等价物；但 runtime 的 spawn 快路径
 * （posix_spawnp）一旦成功就不会走 fork，所以子进程面是可用的。
 * ============================================================ */
#define PX_SP_MAX_SLOT   32
#define PX_SP_MAX_ACT    16
#define PX_PROC_MAX      64    /* 兼容旧名：仅作初始容量参考（表已按需扩容） */

enum { PX_FA_DUP2 = 1, PX_FA_OPEN = 2, PX_FA_CLOSE = 3, PX_FA_CHDIR = 4 };

typedef struct { int type; int fd; int newfd; char *path; int oflag; } px_sp_act;
typedef struct { int used; int n; px_sp_act act[PX_SP_MAX_ACT]; } px_sp_fa;
typedef struct { int used; pid_t pgroup; short flags; } px_sp_at;
typedef struct { int used; pid_t pid; HANDLE h; } px_proc_ent;

static px_sp_fa  g_sp_fa[PX_SP_MAX_SLOT];
static px_sp_at  g_sp_at[PX_SP_MAX_SLOT];
/* W19：进程表由定长 64 改为**按需扩容**。旧行为在表满时先 CreateProcess 成功、
 *   再因为登记失败 CloseHandle 返 EAGAIN ⇒ 子进程变成没人 wait 的孤儿（更坏）。
 *   现在表按 64 起翻倍；真 OOM 才失败（那时子进程按「登记失败」路径收尾）。 */
static px_proc_ent *g_procs = NULL;
static int g_procs_cap = 0;
static CRITICAL_SECTION g_sp_cs;
static volatile LONG g_sp_cs_init = 0;

static void px_sp_lock(void) {
    if (InterlockedCompareExchange(&g_sp_cs_init, 1, 0) == 0)
        InitializeCriticalSection(&g_sp_cs);
    EnterCriticalSection(&g_sp_cs);
}
static void px_sp_unlock(void) { LeaveCriticalSection(&g_sp_cs); }

/* ---- file_actions：句柄即 1 起的槽号（posix_spawn_file_actions_t 只有 4 字节） ---- */
int posix_spawn_file_actions_init(void *p) {
    if (!p) return EINVAL;
    px_sp_lock();
    int idx = -1;
    for (int i = 0; i < PX_SP_MAX_SLOT; i++) if (!g_sp_fa[i].used) { idx = i; break; }
    if (idx < 0) { px_sp_unlock(); return ENOMEM; }
    memset(&g_sp_fa[idx], 0, sizeof(g_sp_fa[idx]));
    g_sp_fa[idx].used = 1;
    px_sp_unlock();
    *(int *)p = idx + 1;
    return 0;
}
int posix_spawn_file_actions_destroy(void *p) {
    if (!p) return EINVAL;
    int idx = *(int *)p - 1;
    if (idx < 0 || idx >= PX_SP_MAX_SLOT) return EINVAL;
    px_sp_lock();
    for (int i = 0; i < g_sp_fa[idx].n; i++) free(g_sp_fa[idx].act[i].path);
    memset(&g_sp_fa[idx], 0, sizeof(g_sp_fa[idx]));
    px_sp_unlock();
    *(int *)p = 0;
    return 0;
}
static px_sp_fa *px_sp_fa_of(const void *p) {
    if (!p) return NULL;
    int idx = *(const int *)p - 1;
    if (idx < 0 || idx >= PX_SP_MAX_SLOT || !g_sp_fa[idx].used) return NULL;
    return &g_sp_fa[idx];
}
static int px_sp_push(int type, void *p, int fd, int newfd, const char *path, int oflag) {
    px_sp_fa *fa = px_sp_fa_of(p);
    if (!fa) return EINVAL;
    char *dup = NULL;
    if (path) {
        size_t n = strlen(path) + 1;
        dup = (char *)malloc(n);
        if (!dup) return ENOMEM;
        memcpy(dup, path, n);
    }
    px_sp_lock();
    if (fa->n >= PX_SP_MAX_ACT) { px_sp_unlock(); free(dup); return EAGAIN; }
    px_sp_act *a = &fa->act[fa->n++];
    a->type = type; a->fd = fd; a->newfd = newfd; a->path = dup; a->oflag = oflag;
    px_sp_unlock();
    return 0;
}
int posix_spawn_file_actions_adddup2(void *p, int fd, int newfd) {
    return px_sp_push(PX_FA_DUP2, p, fd, newfd, NULL, 0);
}
int posix_spawn_file_actions_addclose(void *p, int fd) {
    return px_sp_push(PX_FA_CLOSE, p, fd, -1, NULL, 0);
}
int posix_spawn_file_actions_addopen(void *p, int fd, const char *path, int oflag, mode_t mode) {
    (void)mode;
    if (!path) return EINVAL;
    return px_sp_push(PX_FA_OPEN, p, fd, fd, path, oflag);
}
int posix_spawn_file_actions_addchdir_np(void *p, const char *path) {
    if (!path) return EINVAL;
    return px_sp_push(PX_FA_CHDIR, p, -1, -1, path, 0);
}

/* ---- attrs ---- */
int posix_spawnattr_init(void *p) {
    if (!p) return EINVAL;
    px_sp_lock();
    int idx = -1;
    for (int i = 0; i < PX_SP_MAX_SLOT; i++) if (!g_sp_at[i].used) { idx = i; break; }
    if (idx < 0) { px_sp_unlock(); return ENOMEM; }
    memset(&g_sp_at[idx], 0, sizeof(g_sp_at[idx]));
    g_sp_at[idx].used = 1;
    px_sp_unlock();
    *(int *)p = idx + 1;
    return 0;
}
int posix_spawnattr_destroy(void *p) {
    if (!p) return EINVAL;
    int idx = *(int *)p - 1;
    if (idx < 0 || idx >= PX_SP_MAX_SLOT) return EINVAL;
    px_sp_lock();
    memset(&g_sp_at[idx], 0, sizeof(g_sp_at[idx]));
    px_sp_unlock();
    *(int *)p = 0;
    return 0;
}
static px_sp_at *px_sp_at_of(const void *p) {
    if (!p) return NULL;
    int idx = *(const int *)p - 1;
    if (idx < 0 || idx >= PX_SP_MAX_SLOT || !g_sp_at[idx].used) return NULL;
    return &g_sp_at[idx];
}
int posix_spawnattr_setpgroup(void *p, pid_t pgroup) {
    px_sp_at *at = px_sp_at_of(p);
    if (!at) return EINVAL;
    at->pgroup = pgroup;
    return 0;
}
int posix_spawnattr_setflags(void *p, short flags) {
    px_sp_at *at = px_sp_at_of(p);
    if (!at) return EINVAL;
    at->flags = flags;
    return 0;
}

/* ---- 命令行拼装（MSVCRT 引号规则） ---- */
static int px_sp_build_cmdline(char *const argv[], char **out) {
    size_t cap = 256, len = 0;
    char *b = (char *)malloc(cap);
    if (!b) return -1;
    for (int i = 0; argv && argv[i]; i++) {
        const char *s = argv[i];
        size_t need = strlen(s) * 2 + 8;
        while (len + need + 2 > cap) {
            cap *= 2;
            char *nb = (char *)realloc(b, cap);
            if (!nb) { free(b); return -1; }
            b = nb;
        }
        if (i) b[len++] = ' ';
        int quote = (*s == 0);
        for (const char *q = s; *q && !quote; q++)
            if (*q == ' ' || *q == '\t' || *q == '"') quote = 1;
        if (!quote) {
            size_t l = strlen(s);
            memcpy(b + len, s, l);
            len += l;
        } else {
            b[len++] = '"';
            const char *q = s;
            while (*q) {
                size_t bs = 0;
                while (*q == '\\') { bs++; q++; }
                if (*q == '"') {
                    for (size_t k = 0; k < bs * 2 + 1; k++) b[len++] = '\\';
                    b[len++] = '"';
                    q++;
                } else if (*q == 0) {
                    for (size_t k = 0; k < bs * 2; k++) b[len++] = '\\';
                } else {
                    for (size_t k = 0; k < bs; k++) b[len++] = '\\';
                    b[len++] = *q++;
                }
            }
            b[len++] = '"';
        }
    }
    b[len] = 0;
    *out = b;
    return 0;
}

/* ---- 环境块（POSIX envp → Windows 双 NUL 块） ---- */
static char *px_sp_build_env(char *const envp[], size_t *outlen) {
    size_t cap = 4096, len = 0;
    char *b = (char *)malloc(cap);
    if (!b) return NULL;
    for (int i = 0; envp && envp[i]; i++) {
        size_t l = strlen(envp[i]) + 1;
        while (len + l + 2 > cap) {
            cap *= 2;
            char *nb = (char *)realloc(b, cap);
            if (!nb) { free(b); return NULL; }
            b = nb;
        }
        memcpy(b + len, envp[i], l);
        len += l;
    }
    b[len++] = 0;
    *outlen = len;
    return b;
}

/* ---- 可执行文件定位：带分隔符按原样，否则查 PATH + .exe ---- */
static int px_sp_resolve(const char *file, char *out, size_t cap) {
    if (strchr(file, '/') || strchr(file, '\\')) {
        snprintf(out, cap, "%s", file);
        return 0;
    }
    char full[MAX_PATH * 2];
    DWORD n = SearchPathA(NULL, file, ".exe", (DWORD)sizeof(full), full, NULL);
    if (n == 0 || n >= sizeof(full)) return -1;
    snprintf(out, cap, "%s", full);
    return 0;
}

/* ---- 子进程登记（waitpid / kill 靠它找句柄） ---- */
static void px_proc_lock(void) { px_sp_lock(); }
static void px_proc_unlock(void) { px_sp_unlock(); }

/* 调用方持锁：保证容量 ≥ n（翻倍增长） */
static int px_proc_reserve(int n) {
    if (n <= g_procs_cap) return 0;
    int ncap = g_procs_cap ? g_procs_cap : 64;
    while (ncap < n) ncap *= 2;
    px_proc_ent *np = (px_proc_ent *)realloc(g_procs, sizeof(px_proc_ent) * (size_t)ncap);
    if (!np) return -1;
    memset(np + g_procs_cap, 0, sizeof(px_proc_ent) * (size_t)(ncap - g_procs_cap));
    g_procs = np;
    g_procs_cap = ncap;
    return 0;
}

static int px_proc_register(HANDLE h, pid_t pid) {
    px_proc_lock();
    int slot = -1;
    for (int i = 0; i < g_procs_cap; i++)
        if (!g_procs[i].used) { slot = i; break; }
    if (slot < 0) {
        slot = g_procs_cap;
        if (px_proc_reserve(slot + 1) != 0) { px_proc_unlock(); return -1; }
    }
    g_procs[slot].used = 1;
    g_procs[slot].pid = pid;
    g_procs[slot].h = h;
    px_proc_unlock();
    return 0;
}

static int px_proc_find(pid_t pid) {
    for (int i = 0; i < g_procs_cap; i++)
        if (g_procs[i].used && g_procs[i].pid == pid) return i;
    return -1;
}

/* kill：Windows 没有可投递的信号，只有「终止进程」。
 *   sig==0      → 存在性探测（OpenProcess(SYNCHRONIZE)）
 *   SIGKILL/TERM/INT → TerminateProcess（子进程用已登记的句柄，其余现开）
 * 其余信号号 → EINVAL（不假装投递成功）。 */
static int px_proc_kill(pid_t pid, int sig) {
    if (pid <= 0) { errno = ESRCH; return -1; }

    px_proc_lock();
    int slot = px_proc_find(pid);
    HANDLE h = (slot >= 0) ? g_procs[slot].h : NULL;
    px_proc_unlock();

    if (sig == 0) {
        if (h) return 0;
        HANDLE hp = OpenProcess(SYNCHRONIZE, FALSE, (DWORD)pid);
        if (!hp) { errno = ESRCH; return -1; }
        CloseHandle(hp);
        return 0;
    }
    if (sig == 9 || sig == 15 || sig == 2) {
        if (h && TerminateProcess(h, 1)) return 0;
        HANDLE hp = OpenProcess(PROCESS_TERMINATE, FALSE, (DWORD)pid);
        if (!hp) { errno = ESRCH; return -1; }
        BOOL ok = TerminateProcess(hp, 1);
        CloseHandle(hp);
        if (ok) return 0;
        errno = EPERM;
        return -1;
    }
    px_win_shim_note("kill", "Windows 没有可投递的信号：SIGINT/SIGTERM/SIGKILL 一律按「终止进程」处理");
    errno = EINVAL;
    return -1;
}

pid_t fork(void) {
    px_win_shim_warn("fork", "fork 要复制地址空间，Windows 无等价物；请走 posix_spawnp（已实现）");
    errno = ENOSYS;
    return -1;
}

pid_t waitpid(pid_t pid, int *st, int options) {
    if (pid <= 0) { errno = ECHILD; return -1; }   /* 不支持 waitpid(-1)：与 runtime 的约定一致 */
    px_proc_lock();
    int slot = px_proc_find(pid);
    if (slot < 0) { px_proc_unlock(); errno = ECHILD; return -1; }
    HANDLE h = g_procs[slot].h;
    px_proc_unlock();

    DWORD wr;
    if (options & WNOHANG) {
        wr = WaitForSingleObject(h, 0);
        if (wr == WAIT_TIMEOUT) return 0;
    } else {
        wr = WaitForSingleObject(h, INFINITE);
    }
    if (wr != WAIT_OBJECT_0) { errno = ECHILD; return -1; }
    DWORD code = 0;
    GetExitCodeProcess(h, &code);
    if (st) *st = (int)((code & 0xffu) << 8);
    px_proc_lock();
    CloseHandle(h);
    memset(&g_procs[slot], 0, sizeof(g_procs[slot]));
    px_proc_unlock();
    return pid;
}

/* exec 家族：用 mingw CRT 的实现（见 pxcompat.h 说明），此处不定义 */
int posix_spawnp(pid_t *pid, const char *file, const void *fa_p, const void *at_p,
                 char *const argv[], char *const envp[]) {
    if (!pid || !file) return EINVAL;

    char exe[MAX_PATH * 2];
    if (px_sp_resolve(file, exe, sizeof(exe)) != 0) return ENOENT;

    px_sp_fa *fa = px_sp_fa_of(fa_p);
    px_sp_at *at = px_sp_at_of(at_p);

    char *cmdline = NULL;
    if (px_sp_build_cmdline(argv, &cmdline) != 0) return ENOMEM;

    size_t envlen = 0;
    char *envblk = NULL;
    if (envp) {
        envblk = px_sp_build_env(envp, &envlen);
        if (!envblk) { free(cmdline); return ENOMEM; }
    }

    SECURITY_ATTRIBUTES sa;
    sa.nLength = sizeof(sa);
    sa.lpSecurityDescriptor = NULL;
    sa.bInheritHandle = TRUE;

    STARTUPINFOEXA si;
    ZeroMemory(&si, sizeof(si));
    si.StartupInfo.cb = sizeof(STARTUPINFOEXA);
    si.StartupInfo.dwFlags = STARTF_USESTDHANDLES;

    HANDLE hs[3];
    hs[0] = GetStdHandle(STD_INPUT_HANDLE);
    hs[1] = GetStdHandle(STD_OUTPUT_HANDLE);
    hs[2] = GetStdHandle(STD_ERROR_HANDLE);

    /* D1254（M530 · 缺陷 1254）：PROC_THREAD_ATTRIBUTE_HANDLE_LIST 的 lpValue 是**指针**，不是拷贝 ——
     *   MSDN（UpdateProcThreadAttribute）："This value must persist until the attribute list is
     *   destroyed using the DeleteProcThreadAttributeList function"。
     *   修前 `inh[]` 声明在下方 if 块内（块结束即出作用域），编译器把这块栈槽复用给后面的局部量 ⇒
     *   CreateProcessA 再去读句柄清单时读到的已是踩过的数据 ⇒ 真机 Win10 19045 上 GetLastError=87
     *   （ERROR_INVALID_PARAMETER），os_capture/os_spawn/os_popen 一律 null。
     *   修法：inh[] 提到函数作用域（活到 DeleteProcThreadAttributeList 之后），不入内层块。 */
    HANDLE inh[3];
    int ninh = 0;

    char *cwd = NULL;
    int rc = 0;
    int hs_owned[3] = { 0, 0, 0 };   /* 自己复制/打开的句柄：spawn 之后必须关掉，
                                      * 否则父侧留着管道写端 ⇒ 读端永远等不到 EOF */

    if (fa) {
        for (int i = 0; i < fa->n && rc == 0; i++) {
            px_sp_act *a = &fa->act[i];
            if (a->type == PX_FA_DUP2) {
                if (a->newfd < 0 || a->newfd > 2) continue;
                HANDLE src = (HANDLE)_get_osfhandle(a->fd);
                if (src == INVALID_HANDLE_VALUE) { rc = EBADF; break; }
                HANDLE dup = NULL;
                if (!DuplicateHandle(GetCurrentProcess(), src, GetCurrentProcess(),
                                     &dup, 0, TRUE, DUPLICATE_SAME_ACCESS)) { rc = EMFILE; break; }
                if (hs_owned[a->newfd]) CloseHandle(hs[a->newfd]);
                hs[a->newfd] = dup;
                hs_owned[a->newfd] = 1;
            } else if (a->type == PX_FA_OPEN) {
                if (a->newfd < 0 || a->newfd > 2) continue;
                DWORD acc, disp;
                if (a->oflag & O_APPEND)        acc = FILE_APPEND_DATA;
                else if (a->oflag & O_RDWR)     acc = GENERIC_READ | GENERIC_WRITE;
                else if (a->oflag & O_WRONLY)   acc = GENERIC_WRITE;
                else                            acc = GENERIC_READ;
                if (a->oflag & O_CREAT) disp = (a->oflag & O_EXCL) ? CREATE_NEW : OPEN_ALWAYS;
                else                    disp = OPEN_EXISTING;
                wchar_t *wpath = px_win_path_w(a->path);
                HANDLE fh = wpath ? CreateFileW(wpath, acc, FILE_SHARE_READ | FILE_SHARE_WRITE,
                                                &sa, disp, FILE_ATTRIBUTE_NORMAL, NULL)
                                  : INVALID_HANDLE_VALUE;
                free(wpath);
                if (fh == INVALID_HANDLE_VALUE) { rc = ENOENT; break; }
                if (hs_owned[a->newfd]) CloseHandle(hs[a->newfd]);
                hs[a->newfd] = fh;
                hs_owned[a->newfd] = 1;
            } else if (a->type == PX_FA_CHDIR) {
                cwd = a->path;
            }
            /* PX_FA_CLOSE：由下方的 HANDLE_LIST 精确放行，无需单条处理 */
        }
    }

    SIZE_T attr_size = 0;
    InitializeProcThreadAttributeList(NULL, 1, 0, &attr_size);
    LPPROC_THREAD_ATTRIBUTE_LIST alist = (LPPROC_THREAD_ATTRIBUTE_LIST)malloc(attr_size);
    if (alist && InitializeProcThreadAttributeList(alist, 1, 0, &attr_size)) {
        for (int i = 0; i < 3; i++)
            if (hs[i] && hs[i] != INVALID_HANDLE_VALUE) inh[ninh++] = hs[i];
        /* 精确放行：只有三个标准句柄进子进程。失败则退回「继承全部可继承句柄」，
         * 并去掉 EXTENDED 标志（老系统/wine 对 STARTUPINFOEX 支持不全）。
         * ⚠️ inh[] 是函数作用域量（D1254）：UpdateProcThreadAttribute 只存指针不拷贝，
         *    必须活到 CreateProcessA 返回 + DeleteProcThreadAttributeList 之后。 */
        if (UpdateProcThreadAttribute(alist, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                                      inh, sizeof(HANDLE) * (SIZE_T)ninh, NULL, NULL)) {
            si.lpAttributeList = alist;
        } else {
            px_win_shim_note("posix_spawn(句柄列表)", "UpdateProcThreadAttribute 失败 ⇒ 退回继承全部可继承句柄");
            si.lpAttributeList = NULL;
        }
    } else {
        si.lpAttributeList = NULL;
    }

    si.StartupInfo.hStdInput  = hs[0];
    si.StartupInfo.hStdOutput = hs[1];
    si.StartupInfo.hStdError  = hs[2];
    si.StartupInfo.cb = si.lpAttributeList ? sizeof(STARTUPINFOEXA) : sizeof(STARTUPINFOA);

    DWORD flags = si.lpAttributeList ? EXTENDED_STARTUPINFO_PRESENT : 0;
    if (at && (at->flags & POSIX_SPAWN_SETPGROUP)) flags |= CREATE_NEW_PROCESS_GROUP;

    PROCESS_INFORMATION pi;
    ZeroMemory(&pi, sizeof(pi));
    if (getenv("PX_WIN_SHIM_DEBUG")) {
        fprintf(stderr, "[PuXian/win32:spawn] exe=%s flags=0x%lx cwd=%s cmdline=%s\n",
                exe, (unsigned long)flags, cwd ? cwd : "(inherit)",
                cmdline ? cmdline : "(null)");
        fflush(stderr);
    }
    BOOL ok = CreateProcessA(exe, cmdline, NULL, NULL, TRUE, flags,
                             envblk, cwd, &si.StartupInfo, &pi);

    /* 父侧不再需要子进程用的句柄副本：不关会让管道读端等不到 EOF */
    for (int i = 0; i < 3; i++)
        if (hs_owned[i]) CloseHandle(hs[i]);

    if (si.lpAttributeList) {
        DeleteProcThreadAttributeList(si.lpAttributeList);
    }
    if (alist) free(alist);
    if (envblk) free(envblk);

    if (!ok) {
        DWORD e = GetLastError();
        fprintf(stderr, "[PuXian/win32] posix_spawnp 失败：exe=%s GetLastError=%lu cmdline=%s\n",
                exe, (unsigned long)e, cmdline ? cmdline : "(null)");
        fflush(stderr);
        free(cmdline);   /* D1254 顺带：修前 free 在 fprintf 之前 ⇒ 失败诊断读已释放内存 */
        switch (e) {
        case ERROR_FILE_NOT_FOUND:
        case ERROR_PATH_NOT_FOUND:  rc = ENOENT; break;
        case ERROR_ACCESS_DENIED:   rc = EACCES; break;
        case ERROR_NOT_ENOUGH_MEMORY:
        case ERROR_OUTOFMEMORY:     rc = ENOMEM; break;
        default:                    rc = EINVAL; break;
        }
        return rc;
    }
    free(cmdline);
    CloseHandle(pi.hThread);
    if (px_proc_register(pi.hProcess, (pid_t)pi.dwProcessId) != 0) {
        CloseHandle(pi.hProcess);
        return EAGAIN;
    }
    *pid = (pid_t)pi.dwProcessId;
    return 0;
}
pid_t setsid(void) { return getpid(); }
uid_t getuid(void)  { return 0; }
uid_t geteuid(void) { return 0; }
gid_t getgid(void)  { return 0; }
pid_t setpgid(pid_t pid, pid_t pgid) { (void)pid; (void)pgid; return 0; }   /* 进程组是 POSIX 概念 */
pid_t getpgid(pid_t pid) { (void)pid; return 0; }

/* setenv/unsetenv/putenv：【真实现】走 CRT 的 _putenv_s（环境块是进程级的） */
int setenv(const char *name, const char *value, int overwrite) {
    if (!name || !*name) { errno = EINVAL; return -1; }
    if (!overwrite && getenv(name)) return 0;
    return _putenv_s(name, value ? value : "") == 0 ? 0 : -1;
}
int unsetenv(const char *name) {
    if (!name || !*name) { errno = EINVAL; return -1; }
    return _putenv_s(name, "") == 0 ? 0 : -1;
}
int setuid(uid_t uid) { (void)uid; return 0; }   /* 无 POSIX 用户模型：恒成功 */
int setgid(gid_t gid) { (void)gid; return 0; }

/* POSIX spawn 的文件动作/属性：**真实现**，见本节开头的
 * posix_spawn_file_actions_* / posix_spawnattr_*（句柄为 1 起的槽号）。 */

long sysconf(int name) {
    SYSTEM_INFO si;
    switch (name) {
    case _SC_NPROCESSORS_ONLN:
        GetSystemInfo(&si);
        return (long)si.dwNumberOfProcessors;
    case _SC_PAGESIZE:
        GetSystemInfo(&si);
        return (long)si.dwPageSize;
    default:
        return -1;
    }
}

/* getrusage/setrlimit：显式桩。setrlimit 返回 -1 是有意的 —— 沙箱的
 * memory_mb 上限在 Windows 上必须**响亮失败**，不能假装生效。 */
int getrusage(int who, void *usage) {
    (void)who;
    if (usage) memset(usage, 0, 144);   /* struct rusage 大小；字段全 0 */
    return 0;
}
/* setrlimit：【部分真实现】
 *   RLIMIT_AS   → Job Object 的 JOB_OBJECT_LIMIT_PROCESS_MEMORY（Win8+ 可嵌套；
 *                 wine/已有作业里 AssignProcessToJobObject 失败时**响亮失败**）
 *   RLIMIT_NOFILE / RLIMIT_CORE → Windows 无对应硬限，恒成功（CRT fd 表规模
 *                 由 _setmaxstdio 控制，不受此限）
 *   其余        → ENOSYS（不假装生效） */
int setrlimit(int resource, const void *rlp) {
    const struct rlimit *rl = (const struct rlimit *)rlp;
    switch (resource) {
    case RLIMIT_NOFILE:
    case RLIMIT_CORE:
        return 0;
    case RLIMIT_AS: {
        if (!rl) { errno = EINVAL; return -1; }
        static HANDLE job = NULL;
        if (!job) {
            job = CreateJobObjectA(NULL, NULL);
            if (!job) {
                px_win_shim_warn("setrlimit(RLIMIT_AS)", "CreateJobObject 失败：沙箱内存上限未生效");
                errno = ENOSYS;
                return -1;
            }
        }
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION li;
        ZeroMemory(&li, sizeof(li));
        if (rl->rlim_cur == RLIM_INFINITY || rl->rlim_cur == 0) {
            li.BasicLimitInformation.LimitFlags = 0;          /* 无上限 */
            li.ProcessMemoryLimit = 0;
        } else {
            li.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_PROCESS_MEMORY;
            li.ProcessMemoryLimit = (SIZE_T)rl->rlim_cur;
        }
        if (!SetInformationJobObject(job, JobObjectExtendedLimitInformation, &li, sizeof(li))) {
            px_win_shim_warn("setrlimit(RLIMIT_AS)", "SetInformationJobObject 失败：沙箱内存上限未生效");
            errno = ENOSYS;
            return -1;
        }
        if (li.BasicLimitInformation.LimitFlags &&
            !AssignProcessToJobObject(job, GetCurrentProcess())) {
            px_win_shim_warn("setrlimit(RLIMIT_AS)",
                             "AssignProcessToJobObject 失败（进程已在不可嵌套的作业中）：内存上限未生效");
            errno = ENOSYS;
            return -1;
        }
        return 0;
    }
    default:
        errno = ENOSYS;
        return -1;
    }
}
int mkfifo(const char *path, mode_t mode) { (void)path; (void)mode; errno = ENOSYS; return -1; }
int chroot(const char *p) { (void)p; errno = ENOSYS; return -1; }

/* ============================================================
 * 10. 终端（【部分实现】控制台属性）
 * ============================================================ */
int tcgetattr(int fd, struct termios *t) {
    if (!t) { errno = EINVAL; return -1; }
    memset(t, 0, sizeof(*t));
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    DWORD mode;
    if (h == INVALID_HANDLE_VALUE || !GetConsoleMode(h, &mode)) { errno = ENOTTY; return -1; }
    if (mode & ENABLE_LINE_INPUT)  t->c_lflag |= ICANON;
    if (mode & ENABLE_ECHO_INPUT)  t->c_lflag |= ECHO;
    if (mode & ENABLE_PROCESSED_INPUT) t->c_lflag |= ISIG;
    t->c_cc[6] = 4;    /* VMIN */
    t->c_cc[5] = 0;    /* VTIME */
    return 0;
}
int tcsetattr(int fd, int act, const struct termios *t) {
    (void)act;
    if (!t) { errno = EINVAL; return -1; }
    HANDLE h = (HANDLE)_get_osfhandle(fd);
    if (h == INVALID_HANDLE_VALUE) { errno = EBADF; return -1; }
    DWORD mode;
    if (!GetConsoleMode(h, &mode)) { errno = ENOTTY; return -1; }
    if (t->c_lflag & ICANON) mode |= ENABLE_LINE_INPUT; else mode &= ~ENABLE_LINE_INPUT;
    if (t->c_lflag & ECHO)   mode |= ENABLE_ECHO_INPUT; else mode &= ~ENABLE_ECHO_INPUT;
    if (t->c_lflag & ISIG)   mode |= ENABLE_PROCESSED_INPUT; else mode &= ~ENABLE_PROCESSED_INPUT;
    if (!SetConsoleMode(h, mode)) { errno = EIO; return -1; }
    return 0;
}
void cfmakeraw(struct termios *t) {
    if (!t) return;
    t->c_lflag &= ~(ECHO | ICANON | ISIG);
    t->c_iflag &= ~ICRNL;
    t->c_oflag &= ~OPOST;
    t->c_cc[6] = 1;   /* VMIN=1 */
    t->c_cc[5] = 0;
}
int tcsendbreak(int fd, int dur) { (void)fd; (void)dur; return 0; }
int tcdrain(int fd) { (void)fd; return 0; }
int cfsetispeed(struct termios *t, unsigned int speed) { if (!t) { errno = EINVAL; return -1; } t->c_ispeed = speed; return 0; }
int cfsetospeed(struct termios *t, unsigned int speed) { if (!t) { errno = EINVAL; return -1; } t->c_ospeed = speed; return 0; }
unsigned int cfgetispeed(const struct termios *t) { return t ? t->c_ispeed : 0; }
unsigned int cfgetospeed(const struct termios *t) { return t ? t->c_ospeed : 0; }

int ioctl(int fd, unsigned long req, ...) {
    va_list ap;
    va_start(ap, req);
    void *arg = va_arg(ap, void *);
    va_end(ap);
    if (req == FIONREAD) {
        if (px_is_sock(fd)) {
            u_long avail = 0;
            if (ioctlsocket((SOCKET)(INT_PTR)fd, FIONREAD, &avail) != 0) {
                errno = px_wsa_to_errno(WSAGetLastError());
                return -1;
            }
            *(int *)arg = (int)avail;
            return 0;
        }
        HANDLE h = (HANDLE)_get_osfhandle(fd);
        DWORD avail = 0;
        if (h != INVALID_HANDLE_VALUE && PeekNamedPipe(h, NULL, 0, NULL, &avail, NULL)) {
            *(int *)arg = (int)avail;
            return 0;
        }
        errno = ENOTTY;
        return -1;
    }
    px_win_shim_warn("ioctl", "只实现 FIONREAD（管道/套接字）；设备类 ioctl 无对应物");
    errno = ENOTTY;
    return -1;
}

/* ============================================================
 * 11. futex / 裸系统调用 / 回溯（【显式桩】）
 * ============================================================ */
long syscall(long num, ...) {
    (void)num;
    px_win_shim_warn("syscall", "Windows 无裸系统调用（STW 屏障在 P0 不启用）");
    errno = ENOSYS;
    return -1;
}
/* 【真实现】backtrace：RtlCaptureStackBackTrace 直接抓返回地址栈
 * （符号化另需 DbgHelp + PDB，这里只给地址，够诊断用）。 */
int backtrace(void **buf, int size) {
    if (!buf || size <= 0) return 0;
    return (int)RtlCaptureStackBackTrace(1, (ULONG)size, buf, NULL);
}
char **backtrace_symbols(void *const *buf, int size) {
    if (!buf || size <= 0) return NULL;
    char **out = (char **)malloc(sizeof(char *) * (size_t)size);
    if (!out) return NULL;
    for (int i = 0; i < size; i++) {
        char tmp[32];
        snprintf(tmp, sizeof(tmp), "%p", buf[i]);
        out[i] = _strdup(tmp);
        if (!out[i]) {
            for (int k = 0; k < i; k++) free(out[k]);
            free(out);
            return NULL;
        }
    }
    return out;
}
void backtrace_symbols_fd(void *const *buf, int size, int fd) {
    if (!buf || size <= 0) return;
    for (int i = 0; i < size; i++) {
        char tmp[48];
        int n = snprintf(tmp, sizeof(tmp), "%p\n", buf[i]);
        if (n > 0) _write(fd, tmp, (unsigned)n);
    }
}

/* ============================================================
 * 12. 时区偏移（runtime.h 的 PX_TM_GMTOFF 后端）——【真实现】
 * ------------------------------------------------------------
 * 做法：把 localtime 与 gmtime 都按「当作 UTC」重新解释成 time_t，
 * 两者之差即偏移秒（自动含 DST，不依赖 Bias 的正负号约定）。
 * ============================================================ */
int64_t px_win_local_gmtoff(void) {
    time_t t = time(NULL);
    struct tm lt, gt;
    if (!localtime_r(&t, &lt) || !gmtime_r(&t, &gt)) return 0;
    time_t lt_utc = _mkgmtime(&lt);
    time_t gt_utc = _mkgmtime(&gt);
    if (lt_utc == (time_t)-1 || gt_utc == (time_t)-1) return 0;
    return (int64_t)(lt_utc - gt_utc);
}
