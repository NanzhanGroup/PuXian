#!/usr/bin/env bash
# ============================================================
# tests/win32/port_guard.sh —— 端口占用时的**可操作**诊断（W25）
# ------------------------------------------------------------
# 背景（2026-12-01 11:09 实测）：run_all 的 ⑥ W19 / ⑦ W20 双双以
#   「端口 18091 已被占用（先停掉旧服务）——环境错」退出。原话无法操作：
#   到底是谁占的？在哪台容器里？要不要 rm？结果两门未判，run_all 只能 exit 2。
#   真凶是一个残留的临时 A/B 脚本反复重启容器。
# 本文件把「被占用」升级成三件事：谁的 PID / 哪个容器 / 一条能直接跑的清理命令。
# 用法：
#   . tests/win32/port_guard.sh
#   port_busy 18091 && { port_explain 18091; exit 2; }
# ============================================================

port_busy() {   # $1=端口 → 0=被占用
  ss -ltn 2>/dev/null | grep -q ":$1 "
}

port_explain() {   # $1=端口；只写 stderr，不改退出码
  local p="$1" holders ctr procs
  echo "端口 $p 已被占用 —— 环境错（本门未判，不记代码回归）" >&2
  holders="$(ss -ltnp 2>/dev/null | awk -v P=":$p" '$4 ~ P')"
  if [ -n "$holders" ]; then
    printf '%s\n' "$holders" | sed 's/^/  监听者: /' >&2
  else
    echo "  监听者: (ss 未给出 PID —— 可能是 --network host 的容器进程)" >&2
  fi
  ctr="$(podman ps --format '{{.Names}}' 2>/dev/null | tr '\n' ' ')"
  [ -n "$ctr" ] && echo "  在跑的容器: $ctr" >&2
  procs="$(ps -eo pid,comm,args 2>/dev/null | grep -E "[w]ine|[p]xwin|[r]un_w2|[v]mware" | head -5)"
  [ -n "$procs" ] && printf '%s\n' "$procs" | sed 's/^/  可疑进程: /' >&2
  echo "  清理（直接可跑）: podman rm -f \$(podman ps -aq)" >&2
  echo "  只查不动:         podman logs <容器名> 2>&1 | tail -20 ; ss -ltnp | grep ':$p '" >&2
}
