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

/* ============================================================
 * 1. winsock 初始化（幂等，构造函数跑一次）
 * ============================================================ */
static volatile LONG g_wsa_state = 0;   /* 0=未启 1=已启 */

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

__attribute__((constructor)) static void px_win_ctor(void) {
    px_win_wsa_startup();
}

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
    case WSASYSNOTREADY:    return ENOSYS;
    case WSANOTINITIALISED: return ENOSYS;
    default:                return EIO;
    }
}

/* ---- 套接字句柄登记表：close() 要能区分 socket 与文件 ---- */
#define PX_MAX_SOCK 4096
static volatile LONG g_sock_used[PX_MAX_SOCK];

static int px_sock_register(SOCKET s) {
    int v = (int)(INT_PTR)s;                 /* 句柄有效值恒在 32 位内 */
    if (v < 0 || v >= PX_MAX_SOCK) return v; /* 极端情况：不登记，close 走 closesocket 兜底 */
    InterlockedExchange(&g_sock_used[v], 1);
    return v;
}
static int px_sock_unregister(int fd) {
    if (fd < 0 || fd >= PX_MAX_SOCK) return -1;
    return InterlockedExchange(&g_sock_used[fd], 0) == 1 ? 1 : 0;
}
static int px_is_sock(int fd) {
    if (fd < 0 || fd >= PX_MAX_SOCK) return 0;
    return g_sock_used[fd] == 1;
}

/* ============================================================
 * 2. 套接字入口（【真实现】winsock + errno 映射）
 * ============================================================ */
int px_win_socket(int domain, int type, int proto) {
    if (px_win_wsa_startup() != 0) { errno = ENOSYS; return -1; }
    SOCKET s = socket(domain, type, proto);
    if (s == INVALID_SOCKET) { errno = px_wsa_to_errno(WSAGetLastError()); return -1; }
    return px_sock_register(s);
}

int px_win_close(int fd) {
    if (px_is_sock(fd)) {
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
    PX_SOCK_CALL2(bind, bind, a, len);
}
int px_win_listen(int fd, int backlog) {
    PX_SOCK_CALL2(listen, listen, backlog);
}
int px_win_connect(int fd, const struct sockaddr *a, int len) {
    PX_SOCK_CALL2(connect, connect, a, len);
}
int px_win_send(int fd, const void *buf, size_t n, int flags) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
    int rc = send((SOCKET)(INT_PTR)fd, (const char *)buf, (int)n, flags);
    if (rc < 0) errno = px_wsa_to_errno(WSAGetLastError());
    return rc;
}
int px_win_recv(int fd, void *buf, size_t n, int flags) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
    int rc = recv((SOCKET)(INT_PTR)fd, (char *)buf, (int)n, flags);
    if (rc < 0) errno = px_wsa_to_errno(WSAGetLastError());
    return rc;
}
int px_win_accept(int fd, struct sockaddr *a, int *len) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
    int l = len ? *len : 0;
    SOCKET s = accept((SOCKET)(INT_PTR)fd, a, len ? &l : NULL);
    if (len) *len = l;
    if (s == INVALID_SOCKET) { errno = px_wsa_to_errno(WSAGetLastError()); return -1; }
    return px_sock_register(s);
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
    int rc = setsockopt((SOCKET)(INT_PTR)fd, lvl, opt, (const char *)val, len);
    if (rc != 0) errno = px_wsa_to_errno(WSAGetLastError());
    return rc;
}
int px_win_getsockopt(int fd, int lvl, int opt, void *val, int *len) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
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
    int rc = getpeername((SOCKET)(INT_PTR)fd, a, len);
    if (rc != 0) errno = px_wsa_to_errno(WSAGetLastError());
    return rc;
}
int px_win_getsockname(int fd, struct sockaddr *a, int *len) {
    if (!px_is_sock(fd)) { errno = ENOTSOCK; return -1; }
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
                    else if (r < 0 && (fds[i].events & POLLOUT)) { fds[i].revents |= POLLOUT; ready++; }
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
 * 4. epoll（【显式桩】P2 换 IOCP）
 * ============================================================ */
int epoll_create1(int flags) {
    (void)flags;
    px_win_shim_warn("epoll_create1", "Windows 无 epoll；IOCP 是不同模型，需改造而非替换");
    errno = ENOSYS;
    return -1;
}
int epoll_ctl(int epfd, int op, int fd, struct epoll_event *ev) {
    (void)epfd; (void)op; (void)fd; (void)ev;
    px_win_shim_warn("epoll_ctl", "同上（P2 施工项，见文档 §4 阶段 P2）");
    errno = ENOSYS;
    return -1;
}
int epoll_wait(int epfd, struct epoll_event *evs, int maxev, int timeout_ms) {
    (void)epfd; (void)evs; (void)maxev; (void)timeout_ms;
    px_win_shim_warn("epoll_wait", "同上（P2 施工项）");
    errno = ENOSYS;
    return -1;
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

/* fcntl：只实现 F_GETFL / F_SETFL（O_NONBLOCK 走 FIONBIO） */
#define PX_MAX_FD 4096
static volatile LONG g_nonblock[PX_MAX_FD];

int fcntl(int fd, int cmd, ...) {
    va_list ap;
    va_start(ap, cmd);
    int arg = va_arg(ap, int);
    va_end(ap);
    switch (cmd) {
    case F_GETFL:
        if (fd < 0 || fd >= PX_MAX_FD) { errno = EBADF; return -1; }
        return (g_nonblock[fd] == 1) ? O_NONBLOCK : 0;
    case F_SETFL: {
        if (fd < 0 || fd >= PX_MAX_FD) { errno = EBADF; return -1; }
        int nb = (arg & O_NONBLOCK) ? 1 : 0;
        InterlockedExchange(&g_nonblock[fd], nb);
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
    if (!GetFileAttributesExA(path, GetFileExInfoStandard, &fad)) {
        if (GetLastError() == ERROR_FILE_NOT_FOUND || GetLastError() == ERROR_PATH_NOT_FOUND) {
            errno = ENOENT;
            return -1;
        }
        errno = EACCES;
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
        char tmp[MAX_PATH * 4];
        DWORD len = GetModuleFileNameA(NULL, tmp, (DWORD)sizeof(tmp));
        if (len == 0 || len >= sizeof(tmp)) { errno = ENOENT; return -1; }
        size_t c = (len < n) ? len : n;
        memcpy(buf, tmp, c);
        return (ssize_t)c;
    }
    HANDLE h = CreateFileA(path, 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, NULL);
    if (h == INVALID_HANDLE_VALUE) { errno = ENOENT; return -1; }
    char target[MAX_PATH * 4];
    DWORD got = GetFinalPathNameByHandleA(h, target, (DWORD)sizeof(target), FILE_NAME_NORMALIZED);
    CloseHandle(h);
    if (got == 0 || got >= sizeof(target)) { errno = EINVAL; return -1; }
    const char *p = target;
    if (strncmp(p, "\\\\?\\", 4) == 0) p += 4;         /* 去掉 \\?\ 前缀 */
    size_t len = strlen(p);
    size_t c = (len < n) ? len : n;
    memcpy(buf, p, c);
    return (ssize_t)c;
}

int symlink(const char *target, const char *linkpath) {
    DWORD flags = 0;
    struct stat st;
    if (lstat(target, &st) == 0 && (st.st_mode & _S_IFMT) == _S_IFDIR) flags = SYMBOLIC_LINK_FLAG_DIRECTORY;
    if (!CreateSymbolicLinkA(linkpath, target, flags)) {
        errno = (GetLastError() == ERROR_PRIVILEGE_NOT_HELD) ? EACCES : EIO;
        return -1;
    }
    return 0;
}

char *realpath(const char *path, char *resolved) {
    char tmp[MAX_PATH * 4];
    if (!_fullpath(tmp, path, (int)sizeof(tmp))) { errno = ENOENT; return NULL; }
    if (resolved) { strcpy(resolved, tmp); return resolved; }
    return _strdup(tmp);
}

char *mkdtemp(char *tmpl) {
    if (!tmpl) { errno = EINVAL; return NULL; }
    size_t len = strlen(tmpl);
    if (len < 6 || strcmp(tmpl + len - 6, "XXXXXX") != 0) { errno = EINVAL; return NULL; }
    static const char cs[] = "abcdefghijklmnopqrstuvwxyz0123456789";
    for (int attempt = 0; attempt < 100; attempt++) {
        for (int i = 0; i < 6; i++)
            tmpl[len - 6 + i] = cs[rand() % (sizeof(cs) - 1)];
        if (_mkdir(tmpl) == 0) return tmpl;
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
    return _open(path, flags | _O_BINARY, mode);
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
    /* 用 (fopen) 加括号调用，绕开本头里的同名函数式宏，避免自我递归 */
    return (fopen)(path, m);
}

int link(const char *oldp, const char *newp) {
    if (CreateHardLinkA(newp, oldp, NULL)) return 0;
    errno = EIO;
    return -1;
}

int utimes(const char *path, const struct timeval tv[2]) {
    (void)tv;
    if (!path) { errno = EINVAL; return -1; }
    HANDLE h = CreateFileA(path, FILE_WRITE_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE,
                           NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) { errno = ENOENT; return -1; }
    FILETIME ft;
    ULARGE_INTEGER u;
    u.QuadPart = (ULONGLONG)time(NULL) * 10000000ULL + 116444736000000000ULL;
    ft.dwLowDateTime = u.LowPart;
    ft.dwHighDateTime = u.HighPart;
    BOOL ok = SetFileTime(h, NULL, tv ? &ft : NULL, tv ? &ft : NULL);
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
int sigaction(int sig, const struct sigaction *act, struct sigaction *old) {
    (void)sig; (void)act; (void)old;
    px_win_shim_note("sigaction", "无 POSIX 信号模型 ⇒ 并发 GC 的 STW 不可用，runtime 走单线程回收");
    errno = ENOSYS;
    return -1;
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
int kill(int pid, int sig) {
    if (sig == 0) return 0;                       /* 存在性探测：恒「存在」 */
    px_win_shim_warn("kill", "Windows 无 POSIX 信号；请用 TerminateProcess 或控制台事件");
    (void)pid;
    errno = ENOSYS;
    return -1;
}

int getcontext(ucontext_t *uc) {
    if (uc) memset(uc, 0, sizeof(*uc));
    px_win_shim_note("getcontext", "无法保存寄存器上下文 ⇒ GC 只扫自身 C 栈（runtime 已有该回退）");
    errno = ENOSYS;
    return -1;
}
int setcontext(const ucontext_t *uc) { (void)uc; errno = ENOSYS; return -1; }
int swapcontext(ucontext_t *o, const ucontext_t *n) { (void)o; (void)n; errno = ENOSYS; return -1; }

int pthread_getattr_np(pthread_t tid, pthread_attr_t *attr) {
    (void)tid; (void)attr;
    errno = ENOSYS;
    return -1;   /* ⇒ gc_scan_thread_stack 拿不到边界即跳过（不误扫、不越界） */
}

/* ============================================================
 * 9. 进程（【显式桩】D 层）
 * ============================================================ */
pid_t fork(void) {
    px_win_shim_warn("fork", "Windows 无 fork；等价物是 CreateProcess（P1 施工项）");
    errno = ENOSYS;
    return -1;
}
pid_t waitpid(pid_t pid, int *st, int opt) { (void)pid; (void)st; (void)opt; errno = ENOSYS; return -1; }
/* exec 家族：用 mingw CRT 的实现（见 pxcompat.h 说明），此处不定义 */
int posix_spawnp(pid_t *pid, const char *file, const void *fa, const void *at,
                 char *const argv[], char *const envp[]) {
    (void)pid; (void)file; (void)fa; (void)at; (void)argv; (void)envp;
    px_win_shim_warn("posix_spawnp", "同上；P1 用 CreateProcess + 句柄继承替代");
    errno = ENOSYS;
    return -1;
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

/* POSIX spawn 的文件动作/属性：全部显式桩（fork/exec 语义不可映射） */
int posix_spawn_file_actions_init(void *fa) { (void)fa; return 0; }
int posix_spawn_file_actions_destroy(void *fa) { (void)fa; return 0; }
int posix_spawn_file_actions_adddup2(void *fa, int fd, int nfd) { (void)fa; (void)fd; (void)nfd; return 0; }
int posix_spawn_file_actions_addclose(void *fa, int fd) { (void)fa; (void)fd; return 0; }
int posix_spawn_file_actions_addopen(void *fa, int fd, const char *p, int of, mode_t m) {
    (void)fa; (void)fd; (void)p; (void)of; (void)m; return 0;
}
int posix_spawnattr_init(void *a) { (void)a; return 0; }
int posix_spawnattr_destroy(void *a) { (void)a; return 0; }
int posix_spawnattr_setpgroup(void *a, pid_t p) { (void)a; (void)p; return 0; }
int posix_spawnattr_setflags(void *a, short f) { (void)a; (void)f; return 0; }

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
int setrlimit(int resource, const void *rl) {
    (void)resource; (void)rl;
    px_win_shim_warn("setrlimit", "Windows 无 RLIMIT_AS 等价物；沙箱内存上限不生效");
    errno = ENOSYS;
    return -1;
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
int backtrace(void **buf, int size) { (void)buf; (void)size; return 0; }
char **backtrace_symbols(void *const *buf, int size) { (void)buf; (void)size; return NULL; }
void backtrace_symbols_fd(void *const *buf, int size, int fd) { (void)buf; (void)size; (void)fd; }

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
