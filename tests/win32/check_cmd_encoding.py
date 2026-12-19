#!/usr/bin/env python3
# ============================================================
# tests/win32/check_cmd_encoding.sh —— Windows .cmd 脚本编码判据（缺陷 1236）
# ------------------------------------------------------------
# 为什么有它（2026-12-18 用户真机回执，CP936 中文机）：
#   tools/win32/baseline.cmd 头部注释是 UTF-8 中文；cmd.exe 按 OEM 代码页
#   936（GBK）解码 UTF-8 字节 ⇒ 奇数个非 ASCII 字节的行把行尾 CR 吃掉 ⇒
#   乱码碎片被当命令执行，刷出 6 行「不是内部或外部命令」。
#   wine（pxwin）不走 GBK 双字节解码 ⇒ 容器里测不出，只能静态判。
#
# 判据：
#   --src <dir>  源件：*.cmd **纯 ASCII**（任何 >0x7F 的字节 ⇒ 红）
#   --pkg <dir>  发行包产物：*.cmd 纯 ASCII **且** 每行 CRLF（LF 单独出现 ⇒ 红）
#   --self-test  判据自证（正控 + 负控，不碰真文件）
#
# 退出码：0 全绿 / 1 有违例 / 2 用法错或目录里没有 *.cmd（前提不成立）
# 用法：tests/win32/check_cmd_encoding.sh --src tools/win32
#       tests/win32/check_cmd_encoding.sh --pkg /tmp/PuXianWin-0.2.525-x86_64
# ============================================================
import glob
import os
import sys
import tempfile


def check_file(path, pkg):
    """返回 None 表示合格，否则返回违例说明字符串。"""
    with open(path, "rb") as f:
        data = f.read()
    bad = [i for i, b in enumerate(data) if b > 0x7F]
    if bad:
        line = data[: bad[0]].count(b"\n") + 1
        return "non-ASCII byte 0x%02x at line %d (%d bytes >0x7F)" % (data[bad[0]], line, len(bad))
    if pkg:
        lines = data.split(b"\n")
        for n, l in enumerate(lines[:-1], 1):
            if not l.endswith(b"\r"):
                return "line %d: LF without CR (not CRLF)" % n
            if b"\r" in l[:-1]:
                return "line %d: stray CR in line body" % n
        if lines[-1] and b"\r" in lines[-1]:
            return "stray CR at EOF"
    return None


def run_dir(d, pkg):
    files = sorted(glob.glob(os.path.join(d, "*.cmd")))
    if not files:
        print("check_cmd_encoding: %s 里没有 *.cmd（前提不成立）" % d, file=sys.stderr)
        return 2
    bad = 0
    for p in files:
        prob = check_file(p, pkg)
        if prob:
            print("  FAIL %s: %s" % (p, prob))
            bad += 1
    mode = "pkg(ASCII+CRLF)" if pkg else "src(ASCII)"
    if bad:
        print("check_cmd_encoding: %s —— %d/%d 违例 ❌" % (mode, bad, len(files)))
        return 1
    print("check_cmd_encoding: %s —— %d 件全绿 ✅" % (mode, len(files)))
    return 0


def selftest():
    P = F = 0
    with tempfile.TemporaryDirectory(prefix="cmdenc.") as t:
        ok = os.path.join(t, "ok.cmd")
        with open(ok, "wb") as f:
            f.write(b"@echo off\r\nrem ASCII only\r\n")
        nonascii = os.path.join(t, "bad_utf8.cmd")
        with open(nonascii, "wb") as f:
            f.write("@echo off\r\nrem 普贤 中文\r\n".encode("utf-8"))
        lfonly = os.path.join(t, "bad_lf.cmd")
        with open(lfonly, "wb") as f:
            f.write(b"@echo off\nrem LF only\n")
        src = os.path.join(t, "src")
        pkg = os.path.join(t, "pkg")
        s1 = os.path.join(t, "src1")
        s2 = os.path.join(t, "src2")
        for x in (src, pkg, s1, s2):
            os.makedirs(x)
        with open(os.path.join(src, "a.cmd"), "wb") as f:
            f.write(b"@echo off\nrem ASCII source, LF is fine\n")
        with open(os.path.join(pkg, "a.cmd"), "wb") as f:
            f.write(b"@echo off\r\nrem pkg CRLF\r\n")
        with open(os.path.join(s1, "a.cmd"), "wb") as f:
            f.write("@echo off\nrem 中文\n".encode("utf-8"))
        with open(os.path.join(s2, "a.cmd"), "wb") as f:
            f.write(b"@echo off\nrem LF in pkg\n")

        def ck(name, got, want):
            nonlocal P, F
            if got == want:
                P += 1
                print("  ok   %s" % name)
            else:
                F += 1
                print("  FAIL %s: got %s want %s" % (name, got, want))

        ck("T1 src ASCII → rc=0", run_dir(src, False), 0)
        ck("T2 pkg ASCII+CRLF → rc=0", run_dir(pkg, True), 0)
        ck("N1 src 含 UTF-8 中文 → rc=1", run_dir(s1, False), 1)
        ck("N2 pkg 里只有 LF → rc=1", run_dir(s2, True), 1)
        ck("N3 check_file 直判 UTF-8 中文非空", check_file(nonascii, False) is not None, True)
        ck("N4 check_file 直判 LF-only（pkg 模式）非空", check_file(lfonly, True) is not None, True)
        ck("N5 前提：空目录 → rc=2", run_dir(os.path.join(t, "noexist"), False), 2)
    print("SELFTEST pass=%d fail=%d" % (P, F))
    return 0 if F == 0 else 1


def main(argv):
    if len(argv) >= 2 and argv[1] == "--self-test":
        return selftest()
    if len(argv) == 3 and argv[1] in ("--src", "--pkg"):
        return run_dir(argv[2], argv[1] == "--pkg")
    print("用法：check_cmd_encoding.sh --src <dir> | --pkg <dir> | --self-test", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
