// ============================================================
// runtime/win32/shim/pxcompat.h —— Windows 平台垫片（P0 转正版）
// ------------------------------------------------------------
// 用途：让 runtime 的 POSIX 源码在 mingw-w64 / zig cc（-target
//       x86_64-windows-gnu）下编译并运行。**只在 _WIN32 下生效**
//       （runtime.h 里 `#ifdef _WIN32` 单点引入，核心逻辑不见 #ifdef）。
//
// 纪律（对应 docs/PORTING_WINDOWS.md §5 第 8/9 条）：
//   1) 本文件是**唯一**的平台条件编译入口；runtime.c 里不散落 #ifdef。
//   2) 每个函数/类型都必须标明是「真实现」还是「显式桩」，桩必须在
//      运行期报错（一次一条，打到 stderr），**禁止静默降级**。
//   3) 与 Linux 行为一致的项（时间/文件/内存/套接字错误映射）走真实现，
//      且不改变调用点的写法（调用点仍是 gmtime_r / mmap / flock …）。
//
// 分档（与文档 §3.3 对齐）：
//   A 纯计算    —— 零改动（不需要垫片）
//   B 文件/进程 —— 本文件用 Win32 映射实现（真实现）
//   C 网络/服务 —— 套接字走 winsock 映射（真实现：句柄+errno 映射）；
//                  epoll 用 WSAPoll+PeekNamedPipe 模拟水平触发（真实现）；
//                  eventfd / signalfd 仍为显式桩
//   D 无实现    —— fork（复制地址空间）/ setcontext / swapcontext / sigaltstack
//                  为显式桩；posix_spawnp、getcontext、kill、backtrace 已真实现
//
// 变更历史：2026-11-30 首版（此前该垫片只存在于东月本机、未入库，
//           导致 --target x86_64-windows 在干净克隆上编不过）。
// ============================================================
#ifndef PX_WIN32_SHIM_PXCOMPAT_H
#define PX_WIN32_SHIM_PXCOMPAT_H

#if !defined(_WIN32)
#error "pxcompat.h 仅用于 Windows 交叉编译（-D_WIN32）；非 Windows 构建不应包含它"
#endif

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef _CRT_SECURE_NO_WARNINGS
#define _CRT_SECURE_NO_WARNINGS
#endif
#ifndef _CRT_NONSTDC_NO_DEPRECATE
#define _CRT_NONSTDC_NO_DEPRECATE
#endif
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0601          /* Win7+：GetTickCount64 / CreateSymbolicLinkA */
#endif

#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <io.h>
#include <direct.h>
#include <process.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>     /* W11：truncate/chmod/access/getcwd 的原始声明必须先解析完，
                        *      否则下面的同名宏会把它们的**声明**也展开成调用 */
#include <dirent.h>     /* W11：DIR / struct dirent（opendir 家族） */
#include <sys/time.h>
#include <time.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdarg.h>
#include <pthread.h>

/* clockid 常量：winpthreads 只给 CLOCK_REALTIME / CLOCK_MONOTONIC，
 * runtime 用到的 _COARSE 变体在 Windows 上无对应物 ⇒ 退化为非 COARSE（语义等价、粒度更细）。 */
#ifndef CLOCK_MONOTONIC_COARSE
#define CLOCK_MONOTONIC_COARSE CLOCK_MONOTONIC
#endif
#ifndef CLOCK_REALTIME_COARSE
#define CLOCK_REALTIME_COARSE CLOCK_REALTIME
#endif
#ifndef CLOCK_BOOTTIME
#define CLOCK_BOOTTIME CLOCK_MONOTONIC
#endif

/* ============================================================
 * 0. 通用：诊断输出（桩被调用时打印一次，禁止静默）
 * ============================================================ */
void px_win_shim_warn(const char *api, const char *why);   /* 响亮：功能会坏 */
void px_win_shim_note(const char *api, const char *why);   /* 静默档：runtime 已有回退 */

/* D1255（M530）：Windows 熵源 —— BCryptGenRandom（bcrypt.dll；tools/px 的 Windows 链接已带 -lbcrypt）。
 * 返回 0 = 成功（n 字节填满）/ -1 = 失败。失败由调用方响亮处理（不许静默降级成 null / 可预测值）。 */
int px_win_entropy(void *buf, size_t n);

/* M531（2026-12-22 · 清歌真机报：ACP=936 时命令行中文参数乱码）：
 * Windows CRT 的 argv 来自 GetCommandLineA（CP_ACP ⇒ GBK 字节），px 内部按 UTF-8 解读。
 * 这里用 GetCommandLineW + CommandLineToArgvW 取 UTF-16 命令行 → UTF-8，按「尾对齐」
 * （off = wargc - argc，兼容 pxvm 的 argv+ai）返回与 (argc, argv) 同数目的一份新数组；
 * 宽字符路失败 ⇒ NULL（调用方回落 CP_ACP 逐项转 UTF-8）。
 * 返回的数组由调用方持有（进程期，argv 不释放）；*out_argc = 实际条数。
 * ⚠️ Windows 链接必须带 -lshell32（CommandLineToArgvW）。 */
char **px_win_argv_utf8(int argc, char **argv, int *out_argc);

/* Windows 无 POSIX 用户/组模型：mingw 的 sys/types.h 连 uid_t/gid_t 都不给。
 * 这里补上「恒为 0」的等价类型（getuid() 永远返回 0）。 */
#ifndef PX_WIN_HAVE_UID_T
#define PX_WIN_HAVE_UID_T 1
typedef unsigned int uid_t;
typedef unsigned int gid_t;
typedef long suseconds_t;
typedef unsigned long long rlim_t;
#endif

/* POSIX 打开标志：mingw 的 fcntl.h 只有 _O_* 家族，没有 O_NONBLOCK。
 * 这里用一个私有位，只经由本垫片的 fcntl() 读写（不对应任何 CRT 标志）。 */
#ifndef O_NONBLOCK
#define O_NONBLOCK 0x4000
#endif
#ifndef O_CLOEXEC
#define O_CLOEXEC 0
#endif
#ifndef O_DIRECTORY
#define O_DIRECTORY 0
#endif
#ifndef O_NOFOLLOW
#define O_NOFOLLOW 0
#endif
#ifndef O_SYNC
#define O_SYNC 0
#endif

/* ============================================================
 * 1b. 路径层（W11）：UTF-8 ↔ UTF-16 + 长路径（\\?\）
 * ------------------------------------------------------------
 * 为什么必须：.px 源码里的路径一律是 **UTF-8 字节串**（Linux 语义）。
 *   Windows 的 ANSI 系列（`CreateFileA` / `fopen` / `_mkdir` / `opendir`）
 *   按**当前代码页**解释这些字节：
 *     · 中文/日文/带重音的路径在非 936 代码页下变成 '?' → 静静写错文件
 *     · 路径 ≥ MAX_PATH(260) 直接失败（ERROR_PATH_NOT_FOUND）
 *   ⇒ 所有路径型调用统一走「UTF-8 → 绝对宽路径 → Win32 W 系列」，
 *     超长时自动加 `\\?\` 前缀（Win32 见到该前缀即关闭 260 截断）。
 * 单点：`px_win_path_w()` —— 要改路径策略只改这一个函数
 *      （与 §5 第 8 条同一条纪律：平台差异不外溢到 runtime.c）。
 * 逃逸阀：`PX_WIN_PATH_ANSI=1` → 退回 ANSI / 相对路径语义。
 *   **它只用于负控**：打开后 w11 用例必须变红，否则说明判据没在测转换。
 *
 * 名字守门（W53）：Windows 会把「尾随空格 / 尾随点」**静默剥掉**（`"a.txt "` 与
 *   `"a.txt"` 是同一个文件 ⇒ 静默覆盖），并把 `':'` 当成 **NTFS 备用数据流**
 *   （`"x:y"` 落盘是 `x` 0 字节 + 数据流 `y` ⇒ 资源管理器/备份/sha256 看到空文件）。
 *   两类都是「不报错、结果不同」，故在本函数同一处**拒收**（errno=EINVAL）：
 *   组件级判定，`"." / ".."`、盘符 `X:`、`\\?\` 前缀不参与。
 *   逃逸阀：`PX_WIN_PATH_STRICT=0`（负控 / 兼容老产物；只读删除不受它影响）。
 * ============================================================ */
wchar_t *px_win_path_w(const char *path);       /* malloc 的绝对宽路径；失败 NULL + errno */
wchar_t *px_win_u8_to_w(const char *s);         /* malloc 的宽串（不绝对化，给 symlink target 用） */
char    *px_win_w_to_u8(const wchar_t *w);      /* malloc 的 UTF-8 串 */

int      px_win_mkdir(const char *path, int mode);
int      px_win_remove(const char *path);
int      px_win_rmdir(const char *path);
int      px_win_rename(const char *from, const char *to);
int      px_win_unlink(const char *path);
int      px_win_stat(const char *path, struct stat *st);
int      px_win_chmod(const char *path, int mode);
int      px_win_truncate(const char *path, long long len);
int      px_win_access(const char *path, int mode);
char    *px_win_getcwd(char *buf, size_t n);
int      px_win_chdir(const char *path);
DIR     *px_win_opendir(const char *path);
struct dirent *px_win_readdir(DIR *d);
int      px_win_closedir(DIR *d);
void     px_win_rewinddir(DIR *d);

#ifndef PX_WIN_PATH_MAPPED
#define PX_WIN_PATH_MAPPED 1
/* mkdir：mingw 只有单参 `mkdir(path)`，POSIX 是双参 `mkdir(path, mode)`。 */
#define mkdir(path, mode)   px_win_mkdir((path), (mode))
#define remove(path)        px_win_remove(path)
#define rmdir(path)         px_win_rmdir(path)
#define rename(from, to)    px_win_rename((from), (to))
#define unlink(path)        px_win_unlink(path)
#define stat(path, st)      px_win_stat((path), (st))
#define chmod(path, mode)   px_win_chmod((path), (mode))
#define truncate(path, len) px_win_truncate((path), (long long)(len))
#define access(path, mode)  px_win_access((path), (mode))
#define getcwd(buf, n)      px_win_getcwd((buf), (n))
#define chdir(path)         px_win_chdir(path)
#define opendir(path)       px_win_opendir(path)
#define readdir(d)          px_win_readdir(d)
#define closedir(d)         px_win_closedir(d)
#undef  rewinddir
#define rewinddir(d)        px_win_rewinddir(d)
#endif

/* open：**强制二进制模式**。
 * 为什么必须：CRT 默认文本模式会把 '\n' 翻成 "\r\n"、读到 "\r\n" 再压回 '\n'
 *   ⇒ 写出的字节与 Linux 不一致（zip / TLS 记录 / PNG 全部损坏）。
 *   Linux 上 open(2) 从不做换行转换，这里必须对齐，否则「同一份源码两边
 *   产物行为一致」这条判据（P0 的 C1）根本不成立。
 * 注意：**stdio 的 stdout/stderr 仍保持文本模式** —— 那是 Windows 控制台
 *   显示多行所必需（纯 '\n' 在 Win32 控制台是「只下移不回车」，会阶梯错行）。 */
int px_win_open(const char *path, int flags, ...);
#ifndef PX_WIN_OPEN_MAPPED
#define PX_WIN_OPEN_MAPPED 1
#define open(path, ...) px_win_open((path), ##__VA_ARGS__)
#endif

/* fopen：同理强制 "b"（在 mode 串里补 b）。实现在 win32_compat.c。 */
FILE *px_win_fopen(const char *path, const char *mode);
#define fopen(path, mode) px_win_fopen((path), (mode))

#ifndef SIGKILL
#define SIGKILL 9
#endif
#ifndef SIGSTOP
#define SIGSTOP 19
#endif
#ifndef SIGCONT
#define SIGCONT 18
#endif
#ifndef SIGQUIT
#define SIGQUIT 3
#endif

/* ============================================================
 * 1. 信号（B 层语义缺口）—— 全部显式桩，仅保留类型/常量
 * ------------------------------------------------------------
 * Windows 无 POSIX 信号模型：无 sigaction/sigaltstack/sigprocmask，
 * 也没有「向任意线程投递并保存 ucontext」的能力。
 * ⇒ 并发 GC 的 stop-the-world 在 Windows 上不可用（P0 走单线程
 *   显式回收，见 runtime 的 g_gc_precise / 无并发路径）。
 * ============================================================ */
typedef unsigned long px_sigword;
typedef struct {
    px_sigword __bits[2];            /* 64 位信号位图，够用 */
} sigset_t;

typedef struct {
    void  *ss_sp;
    int    ss_flags;
    size_t ss_size;
} stack_t;

typedef struct {
    int si_signo;
    int si_code;
    int si_errno;
} siginfo_t;

struct sigaction {
    union {
        void (*sa_handler)(int);
        void (*sa_sigaction)(int, siginfo_t *, void *);
    };
    sigset_t sa_mask;
    int      sa_flags;
    void   (*sa_restorer)(void);
};

#ifndef SIG_BLOCK
#define SIG_BLOCK   0
#define SIG_UNBLOCK 1
#define SIG_SETMASK 2
#endif
#ifndef SA_SIGINFO
#define SA_SIGINFO  4
#endif
#ifndef SA_RESTART
#define SA_RESTART  0x10000000
#endif
#ifndef SIGRTMIN
#define SIGRTMIN    34                /* 仅占位：Windows 上不会真正投递 */
#endif
#ifndef SIGSTKSZ
#define SIGSTKSZ    8192
#endif
/* mingw signal.h 只提供 ANSI 的 6 个信号；POSIX 侧常用的几个补齐编号。
 * Windows 不会真正投递它们（signal() 会返回 SIG_ERR），只为让既有代码编译通过。 */
#ifndef SIGHUP
#define SIGHUP   1
#endif
#ifndef SIGPIPE
#define SIGPIPE  13
#endif
#ifndef SIGALRM
#define SIGALRM  14
#endif
#ifndef SIGUSR1
#define SIGUSR1  10
#endif
#ifndef SIGUSR2
#define SIGUSR2  12
#endif
#ifndef SIGCHLD
#define SIGCHLD  17
#endif

int sigemptyset(sigset_t *set);
int sigfillset(sigset_t *set);
int sigaddset(sigset_t *set, int sig);
int sigdelset(sigset_t *set, int sig);
int sigismember(const sigset_t *set, int sig);
int sigaction(int sig, const struct sigaction *act, struct sigaction *old);
int sigprocmask(int how, const sigset_t *set, sigset_t *old);
int sigaltstack(const stack_t *ss, stack_t *old);
int sigsuspend(const sigset_t *mask);
int raise(int sig);
int kill(int pid, int sig);

/* ============================================================
 * 2. ucontext（B 层语义缺口）—— 结构保留、取上下文为显式桩
 * ------------------------------------------------------------
 * arch_x86_64.h 依赖 ucontext_t + greg_t + REG_* 常量做保守扫描。
 * 这里给出与 glibc x86_64 **同序**的最小结构，让静态代码零改动编译；
 * getcontext 返回 -1（Windows 无该能力），调用方据此退化为
 * 「只扫自己的 C 栈」（gc_scan_stack 的既有回退路径）。
 * ============================================================ */
typedef long long greg_t;

enum {
    REG_R8 = 0, REG_R9, REG_R10, REG_R11, REG_R12, REG_R13, REG_R14, REG_R15,
    REG_RDI, REG_RSI, REG_RBP, REG_RBX, REG_RDX, REG_RAX, REG_RCX, REG_RSP,
    REG_RIP, REG_EFL, REG_CSGSFS, REG_ERR, REG_TRAPNO, REG_OLDMASK, REG_CR2,
    PX_NGREG = REG_CR2 + 1
};

typedef struct { greg_t gregs[PX_NGREG]; } px_mcontext_t;

typedef struct px_ucontext_t {
    unsigned long        uc_flags;
    struct px_ucontext_t *uc_link;
    stack_t              uc_stack;
    px_mcontext_t        uc_mcontext;
} ucontext_t;

int getcontext(ucontext_t *uc);
int setcontext(const ucontext_t *uc);
int swapcontext(ucontext_t *oucp, const ucontext_t *ucp);

/* pthread_getattr_np：winpthreads 无此 API（栈边界不可查）
 * ⇒ 显式桩；gc_scan_thread_stack 会因拿不到边界而跳过（不误扫）。 */
int pthread_getattr_np(pthread_t tid, pthread_attr_t *attr);

/* ============================================================
 * 3. 时间（A/B 层交界）—— 真实现
 * ============================================================ */
struct tm *gmtime_r(const time_t *t, struct tm *out);
struct tm *localtime_r(const time_t *t, struct tm *out);
time_t     timegm(struct tm *tm);
char      *strptime(const char *s, const char *fmt, struct tm *tm);
char      *asctime_r(const struct tm *tm, char *buf);
char      *ctime_r(const time_t *t, char *buf);

/* ============================================================
 * 4. 文件与路径（B 层）—— 真实现为主
 * ============================================================ */
#ifndef S_IFLNK
#define S_IFLNK 0xA000
#endif
/* W33：mingw 没有 _S_IFSOCK / S_IFSOCK。AF_UNIX 端点在 Windows 上是
 *   「打不开的 reparse point」，px_win_stat 要报成 S_IFSOCK 才能与 Linux 一致
 *   （is_file / is_dir 都为假）。这里补一个 POSIX 值，注意不要与 mingw 的
 *   _S_IF* 冲突：_S_IFMT=0xF000，_S_IFDIR=0x4000，_S_IFREG=0x8000。 */
#ifndef _S_IFSOCK
#define _S_IFSOCK 0140000
#endif
#ifndef S_IFSOCK
#define S_IFSOCK _S_IFSOCK
#endif
#ifndef S_ISLNK
#define S_ISLNK(m) (((m) & S_IFMT) == S_IFLNK)
#endif
#ifndef S_ISSOCK
#define S_ISSOCK(m) 0
#endif
#ifndef S_IRUSR
#define S_IRUSR 0400
#define S_IWUSR 0200
#define S_IXUSR 0100
#define S_IRGRP 0040
#define S_IWGRP 0020
#define S_IXGRP 0010
#define S_IROTH 0004
#define S_IWOTH 0002
#define S_IXOTH 0001
#endif

ssize_t pread(int fd, void *buf, size_t n, off_t off);
ssize_t pwrite(int fd, const void *buf, size_t n, off_t off);
int     fsync(int fd);
int     fdatasync(int fd);
int     ftruncate(int fd, off_t len);
int     fcntl(int fd, int cmd, ...);
int     flock(int fd, int op);
int     lstat(const char *path, struct stat *st);
ssize_t readlink(const char *path, char *buf, size_t n);
int     symlink(const char *target, const char *linkpath);
char   *realpath(const char *path, char *resolved);
char   *mkdtemp(char *tmpl);
int     pipe(int fds[2]);
ssize_t getline(char **lineptr, size_t *n, FILE *fp);
char   *strndup(const char *s, size_t n);
int     asprintf(char **out, const char *fmt, ...);
int     vasprintf(char **out, const char *fmt, va_list ap);
char   *dirname(char *path);
char   *basename(char *path);
int     chown(const char *path, int uid, int gid);
int     fchmod(int fd, mode_t mode);
char   *strcasestr(const char *hay, const char *needle);
int     dprintf(int fd, const char *fmt, ...);
int     link(const char *oldp, const char *newp);
int     utimes(const char *path, const struct timeval tv[2]);

#ifndef LOCK_SH
#define LOCK_SH 1
#define LOCK_EX 2
#define LOCK_NB 4
#define LOCK_UN 8
#endif

#ifndef F_GETFL
#define F_GETFL 3
#define F_SETFL 4
#endif

/* ============================================================
 * 5. 进程与资源（D 层：无实现，全部显式桩）
 * ============================================================ */
/* gcc 内建了 fork 的声明（int fork(void)），我们这里用 pid_t 形态声明会触发
 * -Wbuiltin-declaration-mismatch。fork 在本平台是**显式桩**（永远返回 -1+ENOSYS），
 * 声明形态无关语义 ⇒ 局部压掉这条噪音警告，别让它淹没真正的移植告警。 */
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wbuiltin-declaration-mismatch"
pid_t fork(void);
#pragma GCC diagnostic pop
pid_t waitpid(pid_t pid, int *status, int options);
/* execv/execve/execvp 由 mingw CRT 提供（process.h，_CRTIMP 导入）——
 * 这里**不重复声明/定义**：否则会与 dllimport 声明冲突（-Winconsistent-dllimport），
 * 且链接期与 msvcrt 的导入符号重复。语义上 exec* 在 Windows 会「替换当前进程映像」，
 * 与 POSIX 已很接近，可直接用。 */
int   posix_spawnp(pid_t *pid, const char *file,
                   const void *file_actions, const void *attrp,
                   char *const argv[], char *const envp[]);
pid_t setsid(void);
uid_t getuid(void);
uid_t geteuid(void);
gid_t getgid(void);
pid_t setpgid(pid_t pid, pid_t pgid);
pid_t getpgid(pid_t pid);
int   setenv(const char *name, const char *value, int overwrite);
int   setuid(uid_t uid);
int   setgid(gid_t gid);
int   unsetenv(const char *name);

/* POSIX spawn 的「文件动作/属性」API：Windows 上全部为显式桩。
 * 声明它们的唯一目的是让既有调用点编译通过（运行期统一返回 -1 + 一次告警）。 */
int posix_spawn_file_actions_init(void *fa);
int posix_spawn_file_actions_destroy(void *fa);
int posix_spawn_file_actions_adddup2(void *fa, int fd, int newfd);
int posix_spawn_file_actions_addclose(void *fa, int fd);
int posix_spawn_file_actions_addopen(void *fa, int fd, const char *path, int oflag, mode_t mode);
int posix_spawnattr_init(void *attr);
int posix_spawnattr_destroy(void *attr);
int posix_spawnattr_setpgroup(void *attr, pid_t pgroup);
int posix_spawnattr_setflags(void *attr, short flags);
int posix_spawn_file_actions_addchdir_np(void *fa, const char *path);
#ifndef POSIX_SPAWN_SETPGROUP
#define POSIX_SPAWN_SETPGROUP 0x02
#endif
/* 进程等待/资源限制的常量与结构放在**本文件**：win32_compat.c 的
 * waitpid / setrlimit 实现要用到它们（sys/wait.h、sys/resource.h 侧同守卫）。 */
#ifndef PX_WAIT_CONSTS_DEFINED
#define PX_WAIT_CONSTS_DEFINED
#ifndef WNOHANG
#define WNOHANG 1
#endif
#endif
#ifndef PX_RLIMIT_DEFINED
#define PX_RLIMIT_DEFINED
#ifndef RLIMIT_AS
#define RLIMIT_AS     9
#define RLIMIT_CORE   4
#define RLIMIT_NOFILE 7
#define RLIMIT_CPU    0
#define RLIM_INFINITY (~0ULL)
#endif
struct rlimit { unsigned long long rlim_cur, rlim_max; };
#endif

long  sysconf(int name);
int   getrusage(int who, void *usage);
int   setrlimit(int resource, const void *rl);
int   mkfifo(const char *path, mode_t mode);
int   chroot(const char *path);

/* sysconf 常量（只实现 runtime 实际用到的） */
#ifndef _SC_NPROCESSORS_ONLN
#define _SC_NPROCESSORS_ONLN 84
#define _SC_PAGESIZE         30
#define _SC_PAGE_SIZE        _SC_PAGESIZE
#endif

/* ============================================================
 * 6. 内存映射（B 层）—— 真实现（VirtualAlloc / 文件映射）
 * ============================================================ */
#ifndef MAP_FAILED
#define MAP_FAILED ((void *)-1)
#endif
#ifndef PROT_NONE
#define PROT_NONE  0x0
#define PROT_READ  0x1
#define PROT_WRITE 0x2
#define PROT_EXEC  0x4
#endif
#ifndef MAP_SHARED
#define MAP_SHARED    0x01
#define MAP_PRIVATE   0x02
#define MAP_FIXED     0x10
#define MAP_ANONYMOUS 0x20
#define MAP_ANON      MAP_ANONYMOUS
#endif

void *mmap(void *addr, size_t len, int prot, int flags, int fd, off_t off);
int   munmap(void *addr, size_t len);
int   mprotect(void *addr, size_t len, int prot);
int   mlock(const void *addr, size_t len);
int   munlock(const void *addr, size_t len);

/* ============================================================
 * 7. 套接字（C 层）—— 真实现：winsock + errno 映射
 * ------------------------------------------------------------
 * 句柄：Windows 的 SOCKET 在 64 位下仍是 32 位有效值（MS 的句柄
 * 互操作保证），故可无损放进 int（runtime 全程用 int fd）。
 * 错误：winsock 只置 WSAGetLastError，不置 errno ⇒ 这里每个入口
 * 都把 WSA 错误翻成 errno，保持 runtime 的 `errno == EAGAIN` 判断
 * 在 Windows 上同义。
 * ============================================================ */
int px_win_wsa_startup(void);            /* 幂等；构造函数里已调一次 */
int px_win_socket(int domain, int type, int proto);
int px_win_close(int fd);
int px_win_bind(int fd, const struct sockaddr *a, int len);
int px_win_listen(int fd, int backlog);
int px_win_accept(int fd, struct sockaddr *a, int *len);
int px_win_connect(int fd, const struct sockaddr *a, int len);
int px_win_send(int fd, const void *buf, size_t n, int flags);
int px_win_recv(int fd, void *buf, size_t n, int flags);
int px_win_sendto(int fd, const void *buf, size_t n, int flags,
                  const struct sockaddr *a, int len);
int px_win_recvfrom(int fd, void *buf, size_t n, int flags,
                    struct sockaddr *a, int *len);
int px_win_setsockopt(int fd, int lvl, int opt, const void *val, int len);
int px_win_getsockopt(int fd, int lvl, int opt, void *val, int *len);
int px_win_shutdown(int fd, int how);
int px_win_getpeername(int fd, struct sockaddr *a, int *len);
int px_win_getsockname(int fd, struct sockaddr *a, int *len);
int px_win_socketpair(int domain, int type, int proto, int sv[2]);
/* W08：read/write 按 fd 类型分派（套接字 → recv/send，文件 → _read/_write） */
int px_win_read(int fd, void *buf, size_t n);
int px_win_write(int fd, const void *buf, size_t n);

/* ============================================================
 * 8. 终端（B 层）—— 部分真实现（控制台），其余显式桩
 * ============================================================ */
#ifndef ECHO
#define ECHO    0x0008
#define ICANON  0x0002
#define ICRNL   0x0100
#define OPOST   0x0001
#define ISIG    0x0001
#endif
struct termios {
    unsigned int c_iflag, c_oflag, c_cflag, c_lflag;
    unsigned char c_cc[32];
    unsigned int c_ispeed, c_ospeed;
};
#define TCSANOW 0
#define TCSADRAIN 1
#define TCSAFLUSH 2
int tcgetattr(int fd, struct termios *t);
int tcsetattr(int fd, int act, const struct termios *t);
void cfmakeraw(struct termios *t);
int tcsendbreak(int fd, int dur);
int tcdrain(int fd);
int cfsetispeed(struct termios *t, unsigned int speed);
int cfsetospeed(struct termios *t, unsigned int speed);
unsigned int cfgetispeed(const struct termios *t);
unsigned int cfgetospeed(const struct termios *t);

/* ioctl：只实现 FIONREAD（管道/套接字），其余 ENOTTY */
#ifndef FIONREAD
#define FIONREAD 0x541B
#endif
int ioctl(int fd, unsigned long req, ...);

/* ============================================================
 * 9. epoll / eventfd（C 层）—— 显式桩（P2 换 IOCP）
 * ============================================================ */
#ifndef EPOLLIN
#define EPOLLIN   0x001
#define EPOLLOUT  0x004
#define EPOLLERR  0x008
#define EPOLLHUP  0x010
#define EPOLLRDHUP 0x2000
#define EPOLLET   0x80000000u
#define EPOLL_CTL_ADD 1
#define EPOLL_CTL_DEL 2
#define EPOLL_CTL_MOD 3
#endif

/* epoll 类型放在**本文件**：win32_compat.c 只包含 pxcompat.h，
 * 而实现签名里要用到 struct epoll_event（sys/epoll.h 侧同守卫，不会重复定义）。 */
#ifndef PX_EPOLL_TYPES_DEFINED
#define PX_EPOLL_TYPES_DEFINED
typedef union epoll_data {
    void *ptr;
    int fd;
    unsigned int u32;
    unsigned long long u64;
} epoll_data_t;
struct epoll_event { unsigned int events; epoll_data_t data; };
#endif
int epoll_create1(int flags);
int epoll_ctl(int epfd, int op, int fd, struct epoll_event *ev);
int epoll_wait(int epfd, struct epoll_event *evs, int maxev, int timeout_ms);

/* ============================================================
 * 10. poll（C 层）—— 真实现：套接字走 WSAPoll，管道走 PeekNamedPipe
 * ============================================================ */
#ifndef POLLIN
#define POLLIN   0x001
#define POLLPRI  0x002
#define POLLOUT  0x004
#define POLLERR  0x008
#define POLLHUP  0x010
#define POLLNVAL 0x020
#endif
#ifndef POLLRDNORM
#define POLLRDNORM POLLIN
#define POLLWRNORM POLLOUT
#endif
#ifndef POLLRDHUP
#define POLLRDHUP 0
#endif
/* nfds_t 放在**本文件**而不是 poll.h：win32_compat.c 只包含 pxcompat.h，
 * 而 poll() 的实现签名里要用到它（poll.h 侧同样有守卫，不会重复定义）。 */
#ifndef PX_NFDS_T
#define PX_NFDS_T
typedef unsigned long nfds_t;
#endif

/* ============================================================
 * 11. futex / 裸系统调用（M124 STW 屏障）—— 显式桩
 * ============================================================ */
#ifndef FUTEX_WAIT
#define FUTEX_WAIT 0
#define FUTEX_WAKE 1
#endif
long syscall(long num, ...);

/* ============================================================
 * 12. 回溯（诊断用）—— 显式桩（无符号化意义）
 * ============================================================ */
int backtrace(void **buf, int size);
char **backtrace_symbols(void *const *buf, int size);
void backtrace_symbols_fd(void *const *buf, int size, int fd);

/* ============================================================
 * 13. 调用点重定向（宏）—— 只在本文件之外生效
 * ------------------------------------------------------------
 * win32_compat.c 定义 PX_WIN32_COMPAT_IMPL 后包含本头，故不会被下面
 * 的宏自我改写。
 * ============================================================ */
#ifndef PX_WIN32_COMPAT_IMPL

/* 套接字：换成带 errno 映射的入口 */
#define socket     px_win_socket
#define close      px_win_close
#define bind       px_win_bind
#define listen     px_win_listen
#define accept     px_win_accept
#define connect    px_win_connect
#define send       px_win_send
#define recv       px_win_recv
#define sendto     px_win_sendto
#define recvfrom   px_win_recvfrom
#define setsockopt px_win_setsockopt
#define getsockopt px_win_getsockopt
#define shutdown   px_win_shutdown
#define getpeername px_win_getpeername
#define getsockname px_win_getsockname
#define socketpair  px_win_socketpair

#endif /* PX_WIN32_COMPAT_IMPL */

#endif /* PX_WIN32_SHIM_PXCOMPAT_H */
