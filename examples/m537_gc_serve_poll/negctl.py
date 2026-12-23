#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""M537 门 · 负控打桩器（正向 ⇄ 撤回，逐字节可逆）

把 runtime.c 打回**修前**的 1017 形态（三处一起撤）：
  ① px_gc_poll 的 g_active_threads 闸门（修前：只有 g_active_threads<=0 才进静止/追赶档）
  ② 新增的「垃圾量上限」判据（gcap → 1<<62，等于没有）
  ③ bi_tcp_accept 的 px_gc_poll()（修前 accept 不带请求间轮询）

纪律（同 m317 negctl）：每处替换必须**恰 1 处**命中；不符即拒绝写入；
  --restore 用备份逐字节还原（不是逆向替换）。
"""
import os
import shutil
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.environ.get("M537_ROOT") or os.path.abspath(os.path.join(_HERE, "..", ".."))
P = os.path.join(ROOT, "runtime", "runtime.c")
BAK = P + ".m537-negctl.bak"

# ① 静止判定：加回 g_active_threads<=0 闸门（修前只对非 serve 程序生效）
QIES = "            else if (ab >= g_gc_time_floor && la > 0 && now - la >= GC_IDLE_QUIESCE_MS) idle_run = 1;"
QIES_OLD = "            else if (g_active_threads <= 0 && ab >= g_gc_time_floor && la > 0 && now - la >= GC_IDLE_QUIESCE_MS) idle_run = 1;"

# ② 垃圾量上限：gcap → 极大值（判据等于不存在）
CAP = "            long long gcap = __atomic_load_n(&g_gc_live_bytes, __ATOMIC_RELAXED) / 2;"
CAP_OLD = "            long long gcap = (1LL << 62);   /* NEGCTL-537: 撤垃圾量上限 */"

# ③ tcp_accept 的请求间轮询：去掉
ACC = "    px_gc_poll();\n    return px_int(cfd);\n}\n\nstatic LXValue bi_tcp_connect("
ACC_OLD = "    /* NEGCTL-537: 撤 accept 请求间轮询 */\n    return px_int(cfd);\n}\n\nstatic LXValue bi_tcp_connect("

PAIRS = [(QIES, QIES_OLD), (CAP, CAP_OLD), (ACC, ACC_OLD)]


def apply():
    src = open(P, encoding="utf-8").read()
    for new, old in PAIRS:
        n = src.count(new)
        if n != 1:
            sys.exit("NEGCTL-537: 命中 %d 处（要求恰 1）: %r" % (n, new[:60]))
        src = src.replace(new, old)
    if not os.path.exists(BAK):
        shutil.copy2(P, BAK)
    open(P, "w", encoding="utf-8").write(src)
    print("NEGCTL-537: 已打桩 3 处（备份 %s）" % BAK)


def restore():
    if not os.path.exists(BAK):
        sys.exit("NEGCTL-537: 没有备份可还原")
    shutil.copy2(BAK, P)
    os.remove(BAK)
    print("NEGCTL-537: 已还原")


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--restore":
        restore()
    else:
        apply()
