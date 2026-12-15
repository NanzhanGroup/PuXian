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
ENVFAIL=0
# W24b：门返回值分三档 —— 0 绿 / 1 代码回归 / 2 环境错（本机不可判：宿主争抢使时延类判据失真）。
#   2 不再被记成 1，但也不判绿：全绿且无 env 才 exit 0；有 env 未判 → exit 2。
gate() {   # $1=名称 $2..=命令
  local name="$1"; shift
  "$@"; local r=$?
  [ "$r" = 0 ] && return 0
  if [ "$r" = 2 ]; then
    echo "⚠️  $name：环境错（rc=2）⇒ 本门未判（不记代码回归，也不记绿）"
    ENVFAIL=$((ENVFAIL + 1))
  else
    echo "❌ $name：判红（rc=$r）"
    rc=1
  fi
  return 0
}
chmod +x tests/win32/env_steal.sh 2>/dev/null
STEAL="$(tests/win32/env_steal.sh 2)"
echo "环境自证：宿主 CPU steal=${STEAL}%（时延判据对宿主争抢极敏感：W24 实测 31% 时正控全红）"
if [ "${STEAL:-0}" -ge 10 ]; then
  echo "⚠️  宿主争抢偏高（steal=${STEAL}% ≥ 10%）：本轮**时延类判据**（W19 ⑥ / W20 / W21）可能假红。"
  echo "   这些脚本判红时会再采样一次并以 rc=2（环境错）退出，不记成代码回归；其余门照常跑。"
fi
echo "########## ⓪ 量具自测：lat_best_of 是否真的「取最好、不放水」##########"
# W24b：量具没自证过就不许拿来判代码（曾抓出 lat__short 两次 sed 读同一 stdin 的真 bug）
bash tests/win32/selftest_lat_lib.sh || rc=1
# W29：探针的「连接级重试」也要自证 —— 必须能救回被 RST 的连接，且全失败时绝不伪造成功。
python3 tests/win32/probe/retry_selftest.py || rc=1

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
gate run_w19_evloop   tests/win32/run_w19_evloop.sh

echo
echo "########## ⑦ W20：2000 并发档池曲线（正控 + 池 512 拐点 + 负控 PX_EV_OFF）##########"
gate run_w20_pool     tests/win32/run_w20_pool.sh

echo
echo "########## ⑧ W21：px_serve / SSE 首次事件化（各 正控 + 负控 PX_EV_OFF）##########"
gate run_w21_kinds    tests/win32/run_w21_kinds.sh

echo
echo "########## ⑨ W22：SSE 双阶段量具 + TLS keep-alive A/B ##########"
gate run_w22_tls      tests/win32/run_w22_tls.sh

echo
echo "########## ⑩ W22：px_serve route 分支（handler 协程拆段）并发回归 ##########"
gate run_w22_route    tests/win32/run_w22_route.sh

echo
echo "########## ⑪ W23：px_serve vhost 分支（docroot 覆盖 / handler 拆段 / NULL 回退续管道）##########"
gate run_w23_vhost    tests/win32/run_w23_vhost.sh

echo
echo "########## ⑫ W23：px_serve 段1 中间件（CORS 预检 204 / 内置限流 429）##########"
gate run_w23_mw       tests/win32/run_w23_mw.sh

echo
echo "########## ⑬ W24：keep-alive 1×tick 停顿（正控 0 尖峰 + PX_EV_WAKE=0 负控必现）+ 流水线不丢请求 ##########"
gate run_w24_stall    tests/win32/run_w24_stall.sh

echo
echo "########## ⑭ W25：QUIC 裁剪四入口必须「响亮」（R1002 / 内置 R1001 / Linux 正控 / 无库证明）##########"
gate run_w25_quic     tests/win32/run_w25_quic_cut.sh

echo
echo "########## ⑮ W32：发行包内容审计（包里装的必须是最新合格 runtime 对象）##########"
#   0.2.0~0.3.5 全系列都栽在这一格上：打包脚本按「.o 最多的目录」选，
#   并列时取到字典序最旧的一个 ⇒ 包里是 W11 之前的 runtime，真机中文路径必败。
gate run_w32_pkg      tests/win32/run_w32_pkg_audit.sh

echo
echo "########## ⑯ W37：Windows 默认存档（UTF-8 BOM / CRLF）必须直接能编译 ##########"
#   记事本 / VS Code 存出来的文件带 BOM 或 CRLF；此前两条轨都报错，而报错指向
#   'print' 或 '\r'，用户看不出是编码问题。判据见 tests/win32/run_w37_encoding.sh。
gate run_w37_enc      tests/win32/run_w37_encoding.sh

echo
echo "########## ⑰ W38：epoll 后端分派 + IOCP 后端（poll 回归 / IOCP 等价 / 负控必红 / 背压）##########"
#   开关 PX_WIN_IO=poll(默认)|iocp：IOCP 后端把完成包取走即入预读缓冲，epoll_wait 观察
#   「缓冲非空 ⇒ EPOLLIN」（真 LT），recv 先吃缓冲、吃空才补投。负控 PX_IOCP_NEG=1
#   故意做成「一次性置位」，长连接第二个请求必须等不到事件 —— 负控不红就说明判据没在测语义。
gate run_w38_iocp     tests/win32/run_w38_iocp.sh

echo
echo "########## ⑱ W40：队列满时 accept 不得被钉住（两轮不粘住 + 负控旋钮）##########"
#   旧实现队列满时逐条等满 3s 才拒绝 ⇒ 风暴期监听停摆（backlog 打满、新连接连不上）。
#   accept 侧改 20ms 预算；负控 PX_ACCEPT_PUSH_TMO_MS=3000 必须同档拒不到 1 条。
gate run_w40_accept   tests/win32/run_w40_accept.sh

echo
echo "########## ⑲ W41/W42：包内 exe 必须「由当前源编出」（垫片指纹 + mtime + 内容指纹）##########"
#   --skip-build 此前无条件信任 bootstrap/win32 里 exe 的年龄；W41 起包内 7 个自举
#   工具逐个校验，任一不过即拒绝打包。W42 补内容指纹（PROVENANCE.tsv：exe sha256 +
#   输入源 src_digest），专治「干净克隆 mtime 全相同 ⇒ 门放行」。门里五个负控/正控
#   （只改新源 / 产物带 _mkdir / 篡改 exe / 源内容变而 mtime 不变 / 干净克隆不假红）。
gate run_w41_binprov  tests/win32/run_w41_binprov.sh

echo
echo "########## ⑳ W43：真机风暴取证脚本自证（正常档 / 容量判据必红 / 负控探活）##########"
#   docs/W39 §7-1 + docs/W40 §6 的「风暴后粘住」只有真机能判，但脚本自身必须先自证：
#   否则把没验过的 cmd 丢给真机 = 让客户替我调试。三例：正常档 PASS、-min 100000 必红、
#   -neg-probe（探活前杀服务）必须判红 —— 没有第三条，「探活 10/10」就是永不红的假判据。
gate run_w43_storm    tests/win32/run_w43_storm.sh

echo
echo "########## ㉑ W5X（M516）：Windows HTTP/2（h2c）真帧循环 + Linux 逐字节对拍 ##########"
#   runtime_h2.c 只经 PxConn 收发（无 _WIN32 分支）⇒ 跨平台免移植；本门验证 wine 下真能跑
#   且与 Linux 同源产物六项输出逐字节一致（prior/upgrade/flow/multi/post/ver）。
gate run_w5x_h2       tests/win32/run_w5x_h2.sh

echo
# rc=2 是「环境错（本机不可判）」：既不冒充代码回归，也不冒充绿灯 —— 单独计数并以 2 退出。
if [ "$rc" = 0 ] && [ "${ENVFAIL:-0}" -gt 0 ]; then
  echo "run_all: ENV-UNJUDGED（$ENVFAIL 门环境错/本机不可判，其余全绿）"; exit 2
fi
if [ "$rc" = 0 ]; then echo "run_all: ALL PASS"; else echo "run_all: FAILED"; fi
exit "$rc"
