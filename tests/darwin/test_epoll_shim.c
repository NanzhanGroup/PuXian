/* tests/darwin/test_epoll_shim.c —— M535：darwin epoll→kqueue 垫片的单测（Linux 宿主跑）
 *
 * 被测 = runtime/darwin/shim/darwin_compat.c（与 macOS 产品构建**同一份源码**），
 * 只把 <sys/event.h> 换成 tests/darwin/mock_include + tests/darwin/kq_mock.c。
 * 断言编号与 selfhost/check_m535_kqueue.sh 的负控表对应（改坏哪一处 ⇒ 哪几条红）。
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/event.h>
#include "sys/epoll.h"

static int g_pass = 0, g_fail = 0;
static const char *g_case = "";

#define CHECK(cond, msg) do { \
    if (cond) { g_pass++; printf("  ok   %s: %s\n", g_case, msg); } \
    else { g_fail++; printf("  FAIL %s: %s (errno=%d)\n", g_case, msg, errno); } \
} while (0)

static void set_nonblock(int fd) {
    int fl = fcntl(fd, F_GETFL, 0);
    if (fl >= 0) fcntl(fd, F_SETFL, fl | O_NONBLOCK);
}

int main(void) {
    int ep, p[2], sv[2], i;
    struct epoll_event ev, out[8];

    /* T1: epoll_create1 可用；无效 epfd 报 EBADF */
    g_case = "T1-create";
    ep = epoll_create1(0);
    CHECK(ep >= 0, "epoll_create1(0) >= 0");
    errno = 0;
    CHECK(epoll_wait(99999, out, 8, 0) < 0 && errno == EBADF, "epoll_wait(无效 epfd) 报 EBADF");

    /* T2: pipe 可读 */
    g_case = "T2-pipe-in";
    CHECK(pipe(p) == 0, "pipe() 成功");
    set_nonblock(p[0]);
    memset(&ev, 0, sizeof(ev));
    ev.events = EPOLLIN | EPOLLRDHUP;
    ev.data.fd = p[0];
    CHECK(epoll_ctl(ep, EPOLL_CTL_ADD, p[0], &ev) == 0, "ADD p[0] 成功");
    CHECK(write(p[1], "x", 1) == 1, "write 1 字节");
    i = epoll_wait(ep, out, 8, 200);
    CHECK(i == 1 && (out[0].events & EPOLLIN) && out[0].data.fd == p[0], "wait 返回可读且 fd 正确");

    /* T3: 无事件超时返回 0 */
    g_case = "T3-timeout";
    i = epoll_wait(ep, out, 8, 0);
    CHECK(i == 1, "超时 0ms：数据仍在 ⇒ 仍报可读（LT）");
    { char b; (void)read(p[0], &b, 1); }
    i = epoll_wait(ep, out, 8, 60);
    CHECK(i == 0, "读空后 wait 超时返回 0");

    /* T4: EPOLL_CTL_DEL 之后再也不报 */
    g_case = "T4-del";
    CHECK(write(p[1], "y", 1) == 1, "再写 1 字节");
    CHECK(epoll_ctl(ep, EPOLL_CTL_DEL, p[0], NULL) == 0, "DEL 成功");
    i = epoll_wait(ep, out, 8, 30);
    CHECK(i == 0, "DEL 后等待不报事件（漏 EV_DELETE 必红）");

    /* T5: 对端关闭 → EPOLLRDHUP */
    g_case = "T5-rdhup";
    close(p[0]); close(p[1]);
    CHECK(pipe(p) == 0, "新 pipe");
    set_nonblock(p[0]);
    memset(&ev, 0, sizeof(ev));
    ev.events = EPOLLIN | EPOLLRDHUP;
    ev.data.fd = p[0];
    CHECK(epoll_ctl(ep, EPOLL_CTL_ADD, p[0], &ev) == 0, "ADD 新 pipe 读端");
    close(p[1]);   /* 关写端 ⇒ 读端 HUP/EOF */
    i = epoll_wait(ep, out, 8, 200);
    CHECK(i == 1 && (out[0].events & EPOLLRDHUP), "对端关闭报 EPOLLRDHUP（EV_EOF→EPOLLRDHUP 映射）");

    /* T6/T7: MOD 改掩码；同 fd 读+写合并成一条 */
    g_case = "T6-mod";
    close(p[0]);
    CHECK(socketpair(AF_UNIX, SOCK_STREAM, 0, sv) == 0, "socketpair");
    set_nonblock(sv[0]);
    memset(&ev, 0, sizeof(ev));
    ev.events = EPOLLIN;
    ev.data.fd = sv[0];
    CHECK(epoll_ctl(ep, EPOLL_CTL_ADD, sv[0], &ev) == 0, "ADD sv[0] 只要 EPOLLIN");
    CHECK(epoll_wait(ep, out, 8, 30) == 0, "无数据 ⇒ 无事件（未挂写滤器）");
    ev.events = EPOLLIN | EPOLLOUT;
    CHECK(epoll_ctl(ep, EPOLL_CTL_MOD, sv[0], &ev) == 0, "MOD 加上 EPOLLOUT");
    i = epoll_wait(ep, out, 8, 200);
    CHECK(i == 1 && (out[0].events & EPOLLOUT), "MOD 后可写事件到达");
    g_case = "T7-merge";
    CHECK(write(sv[1], "z", 1) == 1, "对端写 1 字节");
    i = epoll_wait(ep, out, 8, 200);
    CHECK(i == 1 && (out[0].events & EPOLLIN) && (out[0].events & EPOLLOUT),
          "同 fd 读+写合并为 1 条事件且两位都有（不合并则 i==2 必红）");

    /* T8: EPOLLET → EV_CLEAR 传下去 */
    g_case = "T8-et";
    memset(&ev, 0, sizeof(ev));
    ev.events = EPOLLIN | EPOLLOUT | EPOLLRDHUP | EPOLLET;
    ev.data.fd = sv[0];
    CHECK(epoll_ctl(ep, EPOLL_CTL_MOD, sv[0], &ev) == 0, "MOD 带 EPOLLET（读+写都挂）");
    CHECK((px_mock_kq_flags(ep, sv[0], EVFILT_READ) & EV_CLEAR) != 0, "EPOLLET ⇒ EV_CLEAR 已挂到 READ 滤器");
    CHECK((px_mock_kq_flags(ep, sv[0], EVFILT_WRITE) & EV_CLEAR) != 0, "EPOLLET ⇒ EV_CLEAR 也挂到 WRITE 滤器");

    /* T9..T12: 错误路径 */
    g_case = "T9-add-badfd";
    memset(&ev, 0, sizeof(ev));
    ev.events = EPOLLIN; ev.data.fd = 4242;
    errno = 0;
    CHECK(epoll_ctl(ep, EPOLL_CTL_ADD, 4242, &ev) < 0, "ADD 无效 fd 失败");
    g_case = "T10-readd";
    memset(&ev, 0, sizeof(ev));
    ev.events = EPOLLIN; ev.data.fd = sv[0];
    CHECK(epoll_ctl(ep, EPOLL_CTL_ADD, sv[0], &ev) == 0, "重复 ADD 按刷新处理（fd 复用安全，不报 EEXIST）");
    g_case = "T11-del-unknown";
    errno = 0;
    CHECK(epoll_ctl(ep, EPOLL_CTL_DEL, 4242, NULL) < 0 && errno == ENOENT, "DEL 未登记 fd ⇒ ENOENT");
    g_case = "T12-mod-unknown";
    errno = 0;
    CHECK(epoll_ctl(ep, EPOLL_CTL_MOD, 4242, &ev) < 0 && errno == ENOENT, "MOD 未登记 fd ⇒ ENOENT");

    /* T13: data 原样回传（不是只有 data.fd 一种用法） */
    g_case = "T13-data";
    memset(&ev, 0, sizeof(ev));
    ev.events = EPOLLIN;
    ev.data.u64 = 0xDEADBEEF1234ULL;
    CHECK(epoll_ctl(ep, EPOLL_CTL_MOD, sv[0], &ev) == 0, "MOD 带自定义 data.u64");
    CHECK(write(sv[1], "q", 1) == 1, "再写 1 字节");
    i = epoll_wait(ep, out, 8, 200);
    CHECK(i == 1 && out[0].data.u64 == 0xDEADBEEF1234ULL, "data.u64 原样回传");

    /* T14: maxev=1 截断（不越界） */
    g_case = "T14-maxev";
    i = epoll_wait(ep, out, 1, 100);
    CHECK(i >= 0 && i <= 1, "maxev=1 时返回 ≤1");

    close(sv[0]); close(sv[1]);
    close(ep);
    printf("\nM535-EPOLL-SHIM-TESTS pass=%d fail=%d\n", g_pass, g_fail);
    return g_fail == 0 ? 0 : 1;
}
