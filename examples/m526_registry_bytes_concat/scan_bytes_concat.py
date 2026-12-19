#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# ============================================================
# examples/m526_registry_bytes_concat/scan_bytes_concat.py —— 缺陷 1250 静态扫
# ------------------------------------------------------------
# M522（D1121）后 bytes_concat 只收 bytes（实参非 bytes ⇒ R1002）。
# 本扫描：registry/**/*.px 里每个 bytes_concat(...) 的**顶层实参**，
#   以字符串字面量 / 裸数字 / null / true / false 开头的 ⇒ 打印命中并 rc=1。
#   （bytes("...") / int_to_bytes(...) / 变量 等不算命中）
# 用法：scan_bytes_concat.py <root>     （root 默认 registry）
# ============================================================
import os
import re
import sys

LIT = re.compile(r'^("|\'|[0-9]|null\b|true\b|false\b)')


def split_args(s):
    out, depth, cur, in_str, esc = [], 0, [], None, False
    for ch in s:
        if in_str:
            cur.append(ch)
            if esc:
                esc = False
            elif ch == '\\':
                esc = True
            elif ch == in_str:
                in_str = None
            continue
        if ch in ('"', "'"):
            in_str = ch
            cur.append(ch)
            continue
        if ch in '([{':
            depth += 1
        elif ch in ')]}':
            depth -= 1
        if ch == ',' and depth == 0:
            out.append(''.join(cur))
            cur = []
            continue
        cur.append(ch)
    if ''.join(cur).strip():
        out.append(''.join(cur))
    return out


def scan_file(path):
    hits = []
    src = open(path, encoding='utf-8', errors='replace').read()
    for m in re.finditer(r'\bbytes_concat\s*\(', src):
        i = m.end()
        depth, in_str, esc = 1, None, False
        while i < len(src) and depth > 0:
            ch = src[i]
            if in_str:
                if esc:
                    esc = False
                elif ch == '\\':
                    esc = True
                elif ch == in_str:
                    in_str = None
            elif ch in ('"', "'"):
                in_str = ch
            elif ch == '(':
                depth += 1
            elif ch == ')':
                depth -= 1
            i += 1
        body = src[m.end():i - 1]
        for a in split_args(body):
            if LIT.match(a.strip()):
                line = src.count('\n', 0, m.start()) + 1
                hits.append((path, line, a.strip()[:60]))
    return hits


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else 'registry'
    nfiles = 0
    hits = []
    for dp, dns, fns in os.walk(root):
        for fn in fns:
            if fn.endswith('.px'):
                nfiles += 1
                hits += scan_file(os.path.join(dp, fn))
    print("SCANNED_FILES=%d HITS=%d" % (nfiles, len(hits)))
    for h in hits:
        print("HIT %s:%d arg=[%s]" % h)
    sys.exit(1 if hits else 0)


if __name__ == '__main__':
    main()
