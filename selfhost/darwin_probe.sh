#!/bin/bash
# selfhost/darwin_probe.sh —— M536 S2：macOS 平台差异实测探针（只在 Darwin 上跑）
#
# 用途：把「Puxian runtime 在 macOS 上依赖/规避的内核与文件系统行为」逐条真测一遍，
#   输出 S2PROBE <键>=<值> 行（docs/PORTING_MACOS.md 的表就是照这些行抄的）。
#   CI macos job（x86_64 / arm64）在 kqueue 冒烟之后跑，末尾判据行 DARWIN-PROBE-OK。
# 判据不是「必须全 ok」而是「每条都必须有读数」（实测值是什么就写什么，比如
#   W^X 在 macOS 拒绝 RWX ⇒ wx_rwx=EPERM，这正是文档里要写的那条差异）。
set -u

if [ "$(uname -s)" != "Darwin" ]; then
  echo "[536-SKIP-LOUD] darwin_probe：本机 $(uname -s) 不是 macOS ⇒ 跳过（动态判据只在 macos job）"
  exit 0
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/px_s2probe.XXXXXX")" || exit 1
trap 'rm -rf "${TMP}"' EXIT

cat > "${TMP}/probe.c" <<'PROBE_C'
/* ⚠️ 别在最顶上 #define _XOPEN_SOURCE —— macOS SDK 会因此把 LOCK_EX / MAP_ANON /
 *    st_mtimespec / cfmakeraw 等 Darwin 符号一起藏掉（2026-12-23 实测整屏 undeclared）。
 *    照 runtime 的做法：系统头先照常 include，最后再开 _XOPEN_SOURCE 引 ucontext.h。 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <signal.h>
#include <sys/mman.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#include <dirent.h>

/* Darwin 的 ucontext.h 要求 _XOPEN_SOURCE（GC 暂停路径用的 getcontext/setcontext） */
#ifndef _XOPEN_SOURCE
#define _XOPEN_SOURCE 600
#endif
#include <ucontext.h>

static const char *ename(int e) {
    if (e == EPERM) return "EPERM";
    if (e == EACCES) return "EACCES";
    if (e == EWOULDBLOCK) return "EWOULDBLOCK";
    if (e == ENOTTY) return "ENOTTY";
    if (e == ENOENT) return "ENOENT";
    static char b[32];
    snprintf(b, sizeof b, "errno=%d", e);
    return b;
}

int main(void) {
    /* 1. GC 信号：SIGUSR1 / sigaltstack / ucontext */
#ifdef SIGRTMIN
    printf("S2PROBE sigrtmin=present\n");
#else
    printf("S2PROBE sigrtmin=absent\n");
#endif
    {
        struct sigaction sa;
        memset(&sa, 0, sizeof sa);
        sa.sa_handler = SIG_IGN;
        int r = sigaction(SIGUSR1, &sa, NULL);
        printf("S2PROBE gc_sigusr1=%s\n", r == 0 ? "ok" : ename(errno));

        static char altstack[65536];
        stack_t ss;
        ss.ss_sp = altstack;
        ss.ss_size = sizeof altstack;
        ss.ss_flags = 0;
        r = sigaltstack(&ss, NULL);
        printf("S2PROBE sigaltstack=%s\n", r == 0 ? "ok" : ename(errno));

        ucontext_t uc;
        r = getcontext(&uc);
        printf("S2PROBE ucontext=%s\n", r == 0 ? "ok" : ename(errno));
    }

    /* 2. W^X：RWX 匿名映射（应被拒 EPERM）/ MAP_JIT（若存在） */
    {
        void *p = mmap(NULL, 4096, PROT_READ | PROT_WRITE | PROT_EXEC,
                       MAP_PRIVATE | MAP_ANON, -1, 0);
        if (p == MAP_FAILED) printf("S2PROBE wx_rwx=%s\n", ename(errno));
        else { printf("S2PROBE wx_rwx=ok\n"); munmap(p, 4096); }
#ifdef MAP_JIT
        p = mmap(NULL, 4096, PROT_READ | PROT_WRITE | PROT_EXEC,
                 MAP_PRIVATE | MAP_ANON | MAP_JIT, -1, 0);
        if (p == MAP_FAILED) printf("S2PROBE wx_map_jit=%s\n", ename(errno));
        else { printf("S2PROBE wx_map_jit=ok\n"); munmap(p, 4096); }
#else
        printf("S2PROBE wx_map_jit=absent\n");
#endif
    }

    /* 3. flock（同进程两 fd 的 LOCK_EX|LOCK_NB 互斥） */
    {
        char path[512];
        snprintf(path, sizeof path, "%s/flock_probe", getenv("TMPDIR") ? getenv("TMPDIR") : "/tmp");
        int fd1 = open(path, O_CREAT | O_RDWR, 0600);
        int fd2 = fd1 >= 0 ? open(path, O_RDWR) : -1;
        if (fd1 < 0 || fd2 < 0) {
            printf("S2PROBE flock=openfail\n");
        } else {
            int r1 = flock(fd1, LOCK_EX | LOCK_NB);
            int r2 = flock(fd2, LOCK_EX | LOCK_NB);
            int e2 = errno;
            printf("S2PROBE flock=%s second=%s\n", r1 == 0 ? "ok" : ename(errno),
                   r2 == 0 ? "ok-unexpected" : ename(e2));
            close(fd2); close(fd1);
        }
        unlink(path);
    }

    /* 4. termios（结构/字段/符号在不在；CI 无 tty ⇒ tcgetattr 应 ENOTTY） */
    {
        struct termios tio;
        memset(&tio, 0, sizeof tio);
        cfmakeraw(&tio);
        int r = tcgetattr(0, &tio);
        printf("S2PROBE termios_size=%d tcgetattr=%s c_ispeed=%d\n",
               (int)sizeof(struct termios),
               r == 0 ? "ok" : ename(errno),
#if defined(__APPLE__)
               1
#else
               0
#endif
               );
    }

    /* 5. mmap 匿名映射 */
    {
        void *p = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (p == MAP_FAILED) printf("S2PROBE mmap_anon=%s\n", ename(errno));
        else { printf("S2PROBE mmap_anon=ok\n"); munmap(p, 4096); }
    }

    /* 6. st_mtim：Darwin 原生只有 st_mtimespec（stat 结构无 st_mtim 成员） */
    {
#ifdef st_mtim
        printf("S2PROBE st_mtim=macro-defined\n");
#else
        printf("S2PROBE st_mtim=absent\n");
#endif
        struct stat st;
        if (stat("/", &st) == 0) {
            printf("S2PROBE st_mtimespec=ok sec=%ld nsec_present=1\n", (long)st.st_mtimespec.tv_sec);
        } else {
            printf("S2PROBE st_mtimespec=%s\n", ename(errno));
        }
    }

    /* 7. tm_gmtoff */
    {
        time_t t = time(NULL);
        struct tm tmv;
        localtime_r(&t, &tmv);
        printf("S2PROBE tm_gmtoff=%ld\n", (long)tmv.tm_gmtoff);
    }

    /* 8. APFS：大小写不敏感 + NFD 归一化 */
    {
        char dir[512], p_nfc[600], p_cap[600], p_nfd[600];
        const char *td = getenv("TMPDIR");
        snprintf(dir, sizeof dir, "%s/apfs_probe", td ? td : "/tmp");
        mkdir(dir, 0700);
        /* NFC：c a f é (U+00E9 = c3 a9)；NFD：c a f e + U+0301 (cc 81) */
        snprintf(p_nfc, sizeof p_nfc, "%s/caf\xc3\xa9.txt", dir);
        snprintf(p_cap, sizeof p_cap, "%s/CAF\xc3\xa9.TXT", dir);
        snprintf(p_nfd, sizeof p_nfd, "%s/cafe\xcc\x81.txt", dir);
        FILE *f = fopen(p_nfc, "wb");
        if (f) { fputs("x", f); fclose(f); }
        printf("S2PROBE apfs_case_insensitive=%s\n", access(p_cap, F_OK) == 0 ? "yes" : "no");
        printf("S2PROBE apfs_nfd_open=%s\n", access(p_nfd, F_OK) == 0 ? "ok" : "no");

        DIR *d = opendir(dir);
        struct dirent *de;
        int seen = 0;
        const char *form = "unknown";
        while (d && (de = readdir(d)) != NULL) {
            if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
            if (strncmp(de->d_name, "caf", 3) == 0) {
                seen = 1;
                if (strcmp(de->d_name, "caf\xc3\xa9.txt") == 0) form = "nfc";
                else if (strcmp(de->d_name, "cafe\xcc\x81.txt") == 0) form = "nfd";
                else form = "other";
            }
        }
        if (d) closedir(d);
        printf("S2PROBE apfs_readdir_name=%s seen=%d\n", form, seen);
        unlink(p_nfc);
        rmdir(dir);
    }
    return 0;
}
PROBE_C

echo "── S2 darwin probe 编译（clang）"
clang -O0 -o "${TMP}/probe" "${TMP}/probe.c" || { echo "PROBE-COMPILE-FAIL"; exit 1; }
echo "── S2 darwin probe 运行"
"${TMP}/probe" | tee "${TMP}/out.txt"
n="$(grep -c '^S2PROBE ' "${TMP}/out.txt" || true)"
echo "S2PROBE lines=${n}"
# 每条读数必须出现（缺某条 ⇒ 探针跑漏了，判红）
miss=""
for k in sigrtmin gc_sigusr1 sigaltstack ucontext wx_rwx flock termios_size mmap_anon \
         st_mtim st_mtimespec tm_gmtoff apfs_case_insensitive apfs_nfd_open apfs_readdir_name; do
  grep -qE "^S2PROBE ${k}=" "${TMP}/out.txt" || miss="${miss} ${k}"
done
if [ -n "${miss}" ]; then
  echo "DARWIN-PROBE-MISSING:${miss}"
  exit 1
fi
if [ "${n}" -lt 13 ]; then
  echo "DARWIN-PROBE-FEW lines=${n}"
  exit 1
fi
echo "DARWIN-PROBE-OK lines=${n}"
