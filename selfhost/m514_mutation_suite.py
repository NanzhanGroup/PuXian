#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# =====================================================================
# selfhost/m514_mutation_suite.py —— M514 第二批：**骨干门变异测试**（12 道）
# ---------------------------------------------------------------------
# 立项：/data/autodrive/M514-PLAN.md §3（2026-12-12 用户批准）
# 目的：证明 12 道「必须可信」的门**还会红** —— 不只是这几天绿。
#   每道作业：
#     ① 机械扰动它守护的契约（改一个字节 / 删一处字段 / 换一个采样点）
#     ② 断言门必红
#     ③ 分类：
#          RED-AS-EXPECTED ✅  ·  SILENT-PASS ❌（门失效，最高优先级）
#          TIMEOUT ⚠️（高负载敏感，记 LOAD-SENSITIVE）· ERROR ⚠️（夹具坏）
#     ④ 复核：扰动前 sha / 扰动后 sha / 复原后 sha —— 前后不等、复原==原
#
# 用法：
#   python3 selfhost/m514_mutation_suite.py              # 12 道 + 负控
#   python3 selfhost/m514_mutation_suite.py --list
#   python3 selfhost/m514_mutation_suite.py --only m390_px_semantics
#   python3 selfhost/m514_mutation_suite.py --no-negctl
#   M514_MUT_LOG_DIR=<dir>                               # 日志落盘目录
#
# 负控（--negctl，默认随套件一起跑）：
#   把某道门的判据改成 `exit 0`（本实现：在那道门脚本 shebang 后插一行 exit 0）
#   ⇒ 同一道作业必须报 **SILENT-PASS**（证明分类器不是恒报红）。跑完逐字节复原。
#
# 退出码：0 = 全部 RED-AS-EXPECTED 且负控 SILENT-PASS 成立
#         1 = 有 SILENT-PASS / TIMEOUT / ERROR
#         2 = 用法错 / 前提失败
# =====================================================================
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOG_DIR = os.environ.get("M514_MUT_LOG_DIR", "/tmp/m514-mutation-logs")


def sha_bytes(b):
    return hashlib.sha256(b).hexdigest()


# ── 12 道骨干门：每道一个机械扰动（全部确定性、幂等、可重跑）──────────
# op: replace   exact 1 次出现 old → new
#     append    文件尾追加 text
#     ci_fixture（ci_parity_check：临时夹具，不改仓库文件）
CASES = [
    dict(
        gate="bootstrap_prove",
        why="基准 golden/compiler.c 尾追加一行注释 ⇒ 步骤 2 逐字节 diff 必不等",
        file="selfhost/golden/compiler.c", op="append",
        text="\n/* M514-MUTANT bootstrap_prove */\n",
        cmd=["bash", "selfhost/bootstrap_prove.sh"], timeout=1200,
    ),
    dict(
        gate="engine_parity",
        why="一条负例的 golden 诊断文本追加字节 ⇒ 基准轨/默认轨首行 != golden",
        file="selfhost/golden/errors/lex.lex_b01_tab.txt", op="append",
        text=" M514-MUTANT\n",
        cmd=["./selfhost/engine_parity.sh"], timeout=600,
    ),
    dict(
        gate="m155_nul_bytes",
        why="语义 golden_sem.stdout 尾追加一行 ⇒ 三轨语义输出与 golden 不再逐字节一致",
        file="examples/m155_nul_bytes/golden_sem.stdout", op="append",
        text="\nM514-MUTANT\n",
        cmd=["bash", "examples/m155_nul_bytes/verify.sh"], timeout=600,
    ),
    dict(
        gate="m390_px_semantics",
        why="入库冒烟 surface.px 的 int_floor 断言期望改错（-8→-9）⇒ [H] 冒烟必失败",
        file="examples/m390_px_semantics/surface.px", op="replace",
        old="assert(int_floor(-7.9) == -8, ",
        new="assert(int_floor(-7.9) == -9, ",
        cmd=["bash", "examples/m390_px_semantics/verify.sh"], timeout=300,
    ),
    dict(
        gate="version_golden",
        why="tools/pxlsp.px 的版本字面量改一位（0.2.513→0.2.500）⇒ ③ .px 字面量彼此不等",
        file="tools/pxlsp.px", op="replace",
        old='let PXLSP_VER = "0.2.513"',
        new='let PXLSP_VER = "0.2.500"',
        cmd=["bash", "selfhost/check_version_golden.sh"], timeout=120,
    ),
    dict(
        gate="version_drift",
        why="tools/px SELFHOST_VER 改 0.2.513→0.2.400 ⇒ E1 锚点不等 + E2 距 tag 113 版",
        file="tools/px", op="replace",
        old='SELFHOST_VER="0.2.513"',
        new='SELFHOST_VER="0.2.400"',
        cmd=["bash", "selfhost/check_version_drift.sh"], timeout=120,
    ),
    dict(
        gate="emitc_freeze",
        why="golden/emitc_freeze.sha 首行 out= 哈希翻一位 ⇒ 发射产物指纹对不上",
        file="selfhost/golden/emitc_freeze.sha", op="replace",
        old=" rc=0 out=4b077b23",
        new=" rc=0 out=5b077b23",
        cmd=["bash", "selfhost/emitc_freeze.sh", "--check"], timeout=600,
    ),
    dict(
        gate="ci_parity_check",
        why="夹具：main 的 CI failure + 一个未在台账登记的失败 step ⇒ 必须 GAP(rc=1)",
        op="ci_fixture",
        cmd=None, timeout=120,
    ),
    dict(
        gate="m318_mem_layers",
        why="runtime.c 的 bi_gc_diagnose 删掉 skips 一份 dict 字段（15→14）⇒ [1.7] 必红",
        file="runtime/runtime.c", op="replace",
        old='    px_dict_set(d, "skips", px_int(g_gc_skips));\n',
        new="",
        cmd=["bash", "examples/m318_mem_layers/verify.sh"], timeout=900,
    ),
    dict(
        gate="m166_iter_mutate",
        why="严格性用例 mut_list_append.px 去掉 l.append(9) ⇒ 不再触发 R1003，[2] 必红",
        file="examples/m166_iter_mutate/mut_list_append.px", op="replace",
        old="        l.append(9)\n",
        new="",
        cmd=["bash", "examples/m166_iter_mutate/verify.sh"], timeout=1200,
    ),
    dict(
        gate="m123_http_conn_alive",
        why="srv.px 的 /on 早退条件 ==0 改成 ==2（永不成立）⇒ 断连提前收尾失效，CPU 比值超 30%",
        file="examples/m123_http_conn_alive/srv.px", op="replace",
        old="if http_conn_alive() == 0:",
        new="if http_conn_alive() == 2:",
        cmd=["bash", "examples/m123_http_conn_alive/verify.sh"], timeout=900,
    ),
    dict(
        gate="m144_http_bigbody",
        why="夹具服务端 handler 回写的 sha 改假 ⇒ 客户端逐字节校验必有 FAIL（PASS≠115）",
        file="examples/m144_http_bigbody/http_bigbody.px", op="replace",
        old='    d.set("sha", body_sha(b))',
        new='    d.set("sha", "M514-MUTANT")',
        cmd=["bash", "examples/m144_http_bigbody/verify.sh"], timeout=600,
    ),
]

NEG_CTL_GATE = "version_drift"   # 最便宜的一道（<1s）做 SILENT-PASS 负控


def make_ci_fixture(td):
    fx = os.path.join(td, "fixture")
    os.makedirs(fx)
    with open(os.path.join(fx, "runs.json"), "w", encoding="utf-8") as f:
        f.write('{"workflow_runs":[{"name":"PuXian CI","head_branch":"main",'
                '"head_sha":"deadbeefcafe","conclusion":"failure","status":"completed"}]}\n')
    with open(os.path.join(fx, "jobs.json"), "w", encoding="utf-8") as f:
        f.write('{"jobs":[{"name":"工具链自举质量门","conclusion":"failure",'
                '"steps":[{"name":"m514_mutation_probe","conclusion":"failure"}]}]}\n')
    known = os.path.join(td, "empty_known.tsv")
    with open(known, "w", encoding="utf-8") as f:
        f.write("")
    return ["bash", "packaging/chain/ci_parity_check.sh", "--fixture", fx,
            "--known", known, "--alias", "", "--quiet"]


def apply_mutation(c, td):
    """返回 (path, sha_before, sha_after, orig_bytes, cmd)。失败抛 RuntimeError。"""
    if c["op"] == "ci_fixture":
        return None, "(fixture)", "(fixture)", None, make_ci_fixture(td)
    path = os.path.join(ROOT, c["file"])
    if not os.path.isfile(path):
        raise RuntimeError("目标文件不存在：%s" % c["file"])
    with open(path, "rb") as f:
        orig = f.read()
    sha_before = sha_bytes(orig)
    if c["op"] == "append":
        data = orig + c["text"].encode("utf-8")
    elif c["op"] == "replace":
        old = c["old"].encode("utf-8")
        n = orig.count(old)
        if n != 1:
            raise RuntimeError("锚点不唯一（%d 次）：%s" % (n, c["old"][:60]))
        data = orig.replace(old, c["new"].encode("utf-8"), 1)
    else:
        raise RuntimeError("未知 op：%s" % c["op"])
    sha_after = sha_bytes(data)
    if sha_after == sha_before:
        raise RuntimeError("扰动后 sha 未变（空操作）")
    with open(path, "wb") as f:
        f.write(data)
    return path, sha_before, sha_after, orig, c["cmd"]


def restore(path, orig):
    if path is None or orig is None:
        return "(fixture)"
    with open(path, "wb") as f:
        f.write(orig)
    return sha_bytes(orig)


def run_one(c, log_dir, quiet=False):
    gate = c["gate"]
    t0 = time.time()
    td = tempfile.mkdtemp(prefix="m514mut_")
    path = None
    orig = None
    sha_before = sha_after = sha_restored = None
    rec = dict(gate=gate, cls="ERROR", rc=None, elapsed=0.0, why=c["why"])
    try:
        try:
            path, sha_before, sha_after, orig, cmd = apply_mutation(c, td)
        except Exception as e:  # noqa: BLE001
            rec["detail"] = "扰动失败：%s" % e
            return rec
        out = b""
        try:
            p = subprocess.run(cmd, cwd=ROOT, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT, timeout=c["timeout"])
            rc, out = p.returncode, p.stdout
            if rc == 0:
                rec["cls"] = "SILENT-PASS"
            elif rc in (126, 127):
                rec["cls"] = "ERROR"
            else:
                rec["cls"] = "RED-AS-EXPECTED"
            rec["rc"] = rc
        except subprocess.TimeoutExpired as e:
            rec["cls"] = "TIMEOUT"
            rec["rc"] = 124
            out = e.stdout or b""
        finally:
            pass
        rec["elapsed"] = round(time.time() - t0, 1)
        rec["sha_before"] = sha_before
        rec["sha_after"] = sha_after
    finally:
        sha_restored = restore(path, orig)
        shutil.rmtree(td, ignore_errors=True)
    rec["sha_restored"] = sha_restored
    if path is not None and (sha_restored != sha_before):
        rec["cls"] = "ERROR"
        rec["detail"] = "复原后 sha 不等于扰动前 sha！"
    # 日志落盘
    try:
        os.makedirs(log_dir, exist_ok=True)
        with open(os.path.join(log_dir, "%s.log" % gate), "wb") as f:
            f.write(out)
    except OSError:
        pass
    if not quiet:
        print("  %s  [%s]  rc=%s  %.1fs" % (gate, rec["cls"], rec["rc"], rec["elapsed"]))
        if path is not None:
            print("      sha_before  =%s" % sha_before)
            print("      sha_after   =%s" % sha_after)
            print("      sha_restored=%s" % sha_restored)
        print("      扰动：%s" % c["why"])
        if rec.get("detail"):
            print("      !! %s" % rec["detail"])
    return rec


def run_negctl(log_dir):
    """负控：把某道门的判据改成 exit 0 ⇒ 同一作业必须报 SILENT-PASS。"""
    c = next(x for x in CASES if x["gate"] == NEG_CTL_GATE)
    script = os.path.join(ROOT, "selfhost", "check_version_drift.sh")
    with open(script, "rb") as f:
        orig = f.read()
    sb = sha_bytes(orig)
    first = orig.split(b"\n", 1)
    patched = first[0] + "\nexit 0  # M514-MUTANT negctl: 判据改成 exit 0\n".encode("utf-8") + first[1]
    print("── 负控（SILENT-PASS 分类器自证）：给 selfhost/check_version_drift.sh 开头插 exit 0")
    try:
        with open(script, "wb") as f:
            f.write(patched)
        rec = run_one(c, log_dir, quiet=False)
    finally:
        with open(script, "wb") as f:
            f.write(orig)
    sr = sha_bytes(open(script, "rb").read())
    ok = (rec["cls"] == "SILENT-PASS") and (sr == sb)
    print("   负控结果：%s · 门脚本复原 sha=%s（%s）" % (
        "✅ SILENT-PASS 成立" if ok else "❌ 不成立", sr[:16],
        "一致" if sr == sb else "不一致"))
    return ok


def main():
    args = sys.argv[1:]
    only = None
    no_negctl = False
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--list":
            for c in CASES:
                print("  %-22s %s" % (c["gate"], c["why"]))
            return 0
        if a == "--only":
            i += 1
            only = args[i] if i < len(args) else ""
        elif a == "--no-negctl":
            no_negctl = True
        else:
            print("未知参数：%s" % a, file=sys.stderr)
            return 2
        i += 1

    cases = [c for c in CASES if (only is None or c["gate"] == only)]
    if not cases:
        print("没有匹配的门名：%s" % only, file=sys.stderr)
        return 2

    print("══════ M514 第二批 · 骨干门变异测试（%d 道）══════" % len(cases))
    print("ROOT=%s  LOG=%s" % (ROOT, LOG_DIR))
    t0 = time.time()
    recs = []
    for c in cases:
        recs.append(run_one(c, LOG_DIR))

    cnt = {}
    for r in recs:
        cnt[r["cls"]] = cnt.get(r["cls"], 0) + 1
    total = len(recs)
    red = cnt.get("RED-AS-EXPECTED", 0)
    silent = cnt.get("SILENT-PASS", 0)
    timeout = cnt.get("TIMEOUT", 0)
    error = cnt.get("ERROR", 0)
    print()
    print("── 汇总 ──")
    for r in recs:
        print("  %-22s %-16s rc=%s  %.1fs" % (r["gate"], r["cls"], r["rc"], r["elapsed"]))
    print("M514-MUTATION-SUMMARY total=%d red_as_expected=%d silent_pass=%d timeout=%d error=%d elapsed=%.0fs"
          % (total, red, silent, timeout, error, time.time() - t0))

    negok = True
    if not no_negctl and only is None:
        negok = run_negctl(LOG_DIR)

    if red == total and silent == 0 and timeout == 0 and error == 0 and negok:
        print("M514-MUTATION-SUITE-OK")
        return 0
    print("M514-MUTATION-SUITE-FAIL")
    return 1


if __name__ == "__main__":
    sys.exit(main())
