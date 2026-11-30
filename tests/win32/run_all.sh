#!/usr/bin/env bash
# ============================================================
# tests/win32/run_all.sh —— Windows 移植回归总入口
# ------------------------------------------------------------
#   ① run_win32_tests.sh   .px 用例：Linux 跑 + Windows 跑 → 逐字节对拍
#   ② run_w12_lock.sh      垫片级 C 用例：flock 双实例互斥 + 负控
#   ③ w14_coop_check.sh    协作式安全点：停顿时延正控（Linux + Windows）+ 负控
# 退出码：0 全绿 / 1 有失败
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1

rc=0
echo "########## ① .px 用例（Linux ↔ Windows 对拍）##########"
tests/win32/run_win32_tests.sh || rc=1

echo
echo "########## ② 垫片级 C 用例 ##########"
tests/win32/run_w12_lock.sh || rc=1

echo
echo "########## ③ 协作式安全点（W14）：时延正控 + 负控 ##########"
tests/win32/w14_coop_check.sh      || rc=1
tests/win32/w14_coop_check.sh --win || rc=1

echo
echo "########## ④ W18：epoll/套接字登记表容量边界（正控 + 负控 A/B）##########"
tests/win32/run_w18_epcap.sh      || rc=1

echo
echo "########## ⑤ W19：按 fd/信号号索引的定长数组（正控 + 负控 PX_NB_LEGACY）##########"
tests/win32/run_w19_fdidx.sh      || rc=1

echo
echo "########## ⑥ W19：keep-alive 空闲连接不占 worker（700×3 正控 + 负控 PX_EV_OFF）##########"
tests/win32/run_w19_evloop.sh     || rc=1

echo
echo "########## ⑦ W20：2000 并发档池曲线（正控 + 池 512 拐点 + 负控 PX_EV_OFF）##########"
tests/win32/run_w20_pool.sh       || rc=1

echo
echo "########## ⑧ W21：px_serve / SSE 首次事件化（各 正控 + 负控 PX_EV_OFF）##########"
tests/win32/run_w21_kinds.sh      || rc=1

echo
echo "########## ⑨ W22：SSE 双阶段量具 + TLS keep-alive A/B ##########"
tests/win32/run_w22_tls.sh        || rc=1

echo
echo "########## ⑩ W22：px_serve route 分支（handler 协程拆段）并发回归 ##########"
tests/win32/run_w22_route.sh      || rc=1

echo
echo "########## ⑪ W23：px_serve vhost 分支（docroot 覆盖 / handler 拆段 / NULL 回退续管道）##########"
tests/win32/run_w23_vhost.sh     || rc=1

echo
echo "########## ⑫ W23：px_serve 段1 中间件（CORS 预检 204 / 内置限流 429）##########"
tests/win32/run_w23_mw.sh        || rc=1

echo
if [ "$rc" = 0 ]; then echo "run_all: ALL PASS"; else echo "run_all: FAILED"; fi
exit "$rc"
