// ============================================================
// W12 · flock 双实例互斥（P1 判据：PID 锁必须真生效）
// ------------------------------------------------------------
// 为什么测：PORTING_WINDOWS §3.2 把 flock 列进「垫片是空操作」一档，
//   空操作的后果不是「报错」而是**静默**：两个实例同时起、都拿不到互斥，
//   于是 pid 文件/端口/日志轮转全部失去保护，线上表现为「偶发双进程」。
// 判据：
//   ① 单实例加锁成功；
//   ② 父进程持锁时，子进程（posix_spawnp 起的**独立进程**）加锁被拒 EAGAIN；
//   ③ 负控：PX_WIN_LOCK_NOP=1（flock 恒成功）⇒ ②必须变红，否则判据没在测互斥。
// 用法（由 run_w12_lock.sh 驱动）：
//   w12_lock_probe.exe           父进程：加锁 + 起子进程 + 收尸
//   w12_lock_probe.exe child     子进程：只尝试加锁
// ============================================================
#include "pxcompat.h"
#include <sys/wait.h>   /* 垫片版：WIFEXITED / WEXITSTATUS */
#include <stdio.h>
#include <string.h>

#define LOCKFILE "w12_lock.lock"

static int try_lock(const char *who) {
    int fd = open(LOCKFILE, O_CREAT | O_RDWR, 0644);
    if (fd < 0) {
        printf("%s: open FAIL errno=%d\n", who, errno);
        return -1;
    }
    int r = flock(fd, LOCK_EX | LOCK_NB);
    int e = errno;
    if (r != 0) {
        printf("%s: lock REJECTED errno=%d\n", who, e);
        return (e == EAGAIN || e == EWOULDBLOCK || e == EACCES) ? 1 : 2;
    }
    printf("%s: lock OK\n", who);
    return 0;   /* 持锁到进程退出：Windows 上进程结束时 LockFileEx 自动释放 */
}

int main(int argc, char **argv) {
    if (argc > 1 && strcmp(argv[1], "child") == 0) {
        int r = try_lock("child ");
        return (r == 1) ? 0 : 3;      /* 期望「被拒」；拿到锁 ⇒ 3 */
    }

    printf("=== W12 flock 双实例互斥 ===\n");
    if (try_lock("parent") != 0) {
        printf("RESULT: FAIL (parent 无法加锁)\n");
        return 1;
    }

    char self[2048];
    ssize_t n = readlink("/proc/self/exe", self, sizeof(self) - 1);
    if (n <= 0) {
        printf("RESULT: FAIL (readlink /proc/self/exe)\n");
        return 1;
    }
    self[n] = 0;

    char *args[] = { self, (char *)"child", NULL };
    pid_t pid = 0;
    int rc = posix_spawnp(&pid, self, NULL, NULL, args, NULL);
    if (rc != 0) {
        printf("RESULT: FAIL (posix_spawnp rc=%d)\n", rc);
        return 1;
    }
    int st = 0;
    pid_t w = waitpid(pid, &st, 0);
    if (w < 0) {
        printf("RESULT: FAIL (waitpid)\n");
        return 1;
    }
    int code = WIFEXITED(st) ? WEXITSTATUS(st) : -1;
    printf("parent: child exit code = %d\n", code);
    if (code == 0) {
        printf("RESULT: PASS\n");
        return 0;
    }
    printf("RESULT: FAIL (子进程拿到了本应互斥的锁)\n");
    return 1;
}
