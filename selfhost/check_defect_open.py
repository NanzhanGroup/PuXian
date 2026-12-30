#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
未修缺陷总表守卫（M541 · 门 defect_open_ledger）
==================================================
守的对象：docs/DEFECT_OPEN.md 的「机器读节」（<!-- DEFECT_OPEN:BEGIN --> … END 之间）。

为什么要有这道门（M541 实测）
------------------------------
2026-12-25 用户问「还有已登记未处理的缺陷吗」⇒ 只能 grep CHANGELOG 逐条人肉核「未修」二字，
9 条候选里 3 条其实早已结案（533 结案 M315 · 1135 尾巴 12-10 修 · 267 收口 M409）。
人肉结论每次重算、还会把已结案的当未修（我自己就列错过 533）。
⇒ 立本表 + 本门：清单只有一处，门保证它不自相矛盾、不写查无此号的号。

判据（全部静态 · 不需要编译/网络）
--------------------------------
P1 文件存在 + BEGIN/END 标记成对 + 表头 6 列名固定
P2 每行 6 列 · 编号纯数字 · 状态 ∈ {OPEN, BLOCKED, OUT-OF-REPO, WONTFIX, FIXED}
P3 编号不重复
P4 编号在 CHANGELOG.md 里查得到（数字边界匹配）—— 不许凭空写号
P5 出处列可解析：
     `CHANGELOG M<n>` ⇒ CHANGELOG 里必须有 `## M<n>` 标题
     `docs/NON_GOALS.md NG-k` ⇒ NON_GOALS.md 里必须有 `## NG-k`
     `NEXT-QUEUE` ⇒ 放过（树外台账，CI 里没有）
P6 计数自洽：文里写的「OPEN 计数：N」必须 == 表里 OPEN 行数；OPEN=0 仅限「清账完成」终态（须明写）
P7 WONTFIX 行的编号必须在 docs/NON_GOALS.md 出现（不修必须有理由书）

负控（--self-test 逐条断言必红）
-------------------------------
N1 重复编号 → P3 红 · N2 非法状态 → P2 红 · N3 查无此号（99999）→ P4 红
N4 缺列（5 列）→ P2 红 · N5 出处写不存在的里程碑 → P5 红 · N6 计数写错 → P6 红
N7 WONTFIX 但 NON_GOALS 没写 → P7 红 · 前提自证：正控基线必须 0 违例

退出码：0 全过 · 1 有违例 · 2 用法/输入错 · 3 判据自身失效（读不到文件 / 无标记）
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

LEDGER = os.path.join(ROOT, 'docs', 'DEFECT_OPEN.md')
CHANGELOG = os.path.join(ROOT, 'CHANGELOG.md')
NONGOALS = os.path.join(ROOT, 'docs', 'NON_GOALS.md')

STATUSES = ('OPEN', 'BLOCKED', 'OUT-OF-REPO', 'WONTFIX', 'FIXED')
COLS = ['编号', '状态', '一句话', '出处', '影响面', '建议处置']
BEGIN = '<!-- DEFECT_OPEN:BEGIN -->'
END = '<!-- DEFECT_OPEN:END -->'
RE_COUNT = re.compile(r'OPEN\s*计数\s*[:：]\s*(\d+)')


def _num_in(text, n):
    """数字边界匹配（1015 不能匹配到 11015 / 10150）"""
    return re.search(r'(?<![0-9])%s(?![0-9])' % re.escape(n), text) is not None


def parse_ledger(text):
    """→ (rows, err)。rows: list of dict"""
    i, j = text.find(BEGIN), text.find(END)
    if i < 0 or j < 0 or j < i:
        return None, 'P1 缺 DEFECT_OPEN 标记（BEGIN/END 必须都在且 BEGIN 在前）'
    body = text[i + len(BEGIN):j]
    lines = [l.strip() for l in body.splitlines() if l.strip().startswith('|')]
    if len(lines) < 2:
        return None, 'P1 表体为空（至少要表头 + 分隔行 + 1 行数据）'
    head = [c.strip() for c in lines[0].strip('|').split('|')]
    if head != COLS:
        return None, 'P1 表头不对：期望 %s 实得 %s' % (COLS, head)
    if not re.match(r'^\|[\s:\-|]+\|$', lines[1]):
        return None, 'P1 第 2 行不是 markdown 分隔行'
    rows = []
    for k, ln in enumerate(lines[2:], start=3):
        cells = [c.strip() for c in ln.strip('|').split('|')]
        rows.append({'line': k, 'cells': cells})
    return rows, None


def changelog_heads(cl):
    return set(re.findall(r'^##\s*(M\d+)', cl, re.M))


def nongoals_ngs(ng):
    return set(re.findall(r'^##\s*(NG-\d+)', ng, re.M))


def verify(text, changelog, nongoals):
    """→ (violations:list[str], stats:dict)"""
    v = []
    rows, err = parse_ledger(text)
    if err:
        return [err], {}

    seen = {}
    counts = {s: 0 for s in STATUSES}
    heads = changelog_heads(changelog)
    ngs = nongoals_ngs(nongoals)

    for r in rows:
        c = r['cells']
        if len(c) != len(COLS):
            v.append('P2 第 %d 行列数=%d（应 %d）：%s' % (r['line'], len(c), len(COLS), c[:2]))
            continue
        num, st, one, src, impact, act = c
        if not re.fullmatch(r'\d+', num):
            v.append('P2 编号非纯数字：%r' % num)
            continue
        if st not in STATUSES:
            v.append('P2 编号 %s 状态非法：%r（只许 %s）' % (num, st, '/'.join(STATUSES)))
        if num in seen:
            v.append('P3 编号重复：%s（第 %d 行 与 第 %d 行）' % (num, seen[num], r['line']))
        seen[num] = r['line']
        for name, val in (('一句话', one), ('出处', src), ('影响面', impact), ('建议处置', act)):
            if not val:
                v.append('P2 编号 %s 的「%s」为空' % (num, name))
        if st in counts:
            counts[st] += 1
        # P4 编号必须在 CHANGELOG 里有出处
        if not _num_in(changelog, num):
            v.append('P4 编号 %s 在 CHANGELOG.md 里查不到（凭空写的号？）' % num)
        # P5 出处可解析
        m = re.search(r'CHANGELOG\s+M(\d+)', src)
        if src.startswith('CHANGELOG'):
            if not m:
                v.append('P5 编号 %s 出处写 CHANGELOG 但没写 M<nnn>：%r' % (num, src))
            elif 'M' + m.group(1) not in heads:
                v.append('P5 编号 %s 出处里程碑 M%s 在 CHANGELOG 里没有标题' % (num, m.group(1)))
        elif 'NON_GOALS' in src:
            m2 = re.search(r'(NG-\d+)', src)
            if not m2:
                v.append('P5 编号 %s 出处写 NON_GOALS 但没写 NG-k' % num)
            elif m2.group(1) not in ngs:
                v.append('P5 编号 %s 出处 %s 在 NON_GOALS.md 里没有标题' % (num, m2.group(1)))
        elif src.startswith('NEXT-QUEUE'):
            pass  # 树外台账，CI 里没有 —— 放过
        else:
            v.append('P5 编号 %s 出处形态不认：%r' % (num, src))
        # P7 WONTFIX 必须有理由书
        if st == 'WONTFIX' and not _num_in(nongoals, num):
            v.append('P7 编号 %s 标 WONTFIX 但 docs/NON_GOALS.md 里没写它' % num)

    if len(seen) == 0:
        v.append('P1 表里 0 行数据（空表不算过）')
    if counts['OPEN'] < 1:
        # M546：清账完成终态（M543–M546 清账轮全部结案）—— OPEN=0 合法，但必须显式声明；
        #   防空表由 P1「表里 0 行数据」继续守，计数自洽仍由下文 RE_COUNT 守。
        if '清账完成' not in text:
            v.append('P6 OPEN 行数 = 0 但没有「清账完成」声明（清账表清空须明写终态）')
    m = RE_COUNT.search(text)
    if m and int(m.group(1)) != counts['OPEN']:
        v.append('P6 文里写「OPEN 计数：%s」但表里 OPEN = %d' % (m.group(1), counts['OPEN']))
    return v, {'rows': len(seen), 'counts': counts}


def selftest():
    """正控基线 0 违例 + 7 条负控逐条必红（含前提自证）"""
    cl = ('## M540 · macOS\n## M325 · 门可信度\n## M395 · 拷贝收口（缺陷 749）\n## M462 · strings\n'
          '## M518 · win32\n## M507 · 资源上限（缺陷 1135）\n## M541 · 总表（缺陷 1028）\n')
    ng = '## NG-1 SSH（D1028）\n## NG-2 aarch64\n## NG-3 index_of\n'
    good_row = '| 749 | OPEN | 一句话 | CHANGELOG M395 | 影响面 | 处置 |\n'
    good = ('# t\n\nOPEN 计数：1\n\n' + BEGIN + '\n| 编号 | 状态 | 一句话 | 出处 | 影响面 | 建议处置 |\n'
            '|---|---|---|---|---|---|\n' + good_row + END + '\n')

    cases = []

    def add(name, text, want_substr):
        cases.append((name, text, want_substr))

    # 正控（含 WONTFIX/OUT-OF-REPO 两种合法出处）
    pos = ('# t\n\nOPEN 计数：1\n\n' + BEGIN + '\n| 编号 | 状态 | 一句话 | 出处 | 影响面 | 建议处置 |\n'
           '|---|---|---|---|---|---|\n' + good_row +
           '| 1028 | WONTFIX | ssh | docs/NON_GOALS.md NG-1 | — | 见 NG-1 |\n'
           '| 1135 | OUT-OF-REPO | ws | CHANGELOG M507 | — | 工单 |\n' + END + '\n')
    add('正控基线（3 行合法 · 计数 1）', pos, None)
    add('N1 重复编号', good.replace(END, good_row + END), 'P3 编号重复')
    add('N2 非法状态', good.replace('| 749 | OPEN |', '| 749 | DOING |'), 'P2 编号 749 状态非法')
    add('N3 查无此号', good.replace('| 749 | OPEN | 一句话 | CHANGELOG M395 |', '| 99999 | OPEN | 一句话 | CHANGELOG M395 |'),
        'P4 编号 99999 在 CHANGELOG.md 里查不到')
    add('N4 缺列', good.replace(good_row, '| 749 | OPEN | 一句话 | CHANGELOG M395 | 影响面 |\n'), 'P2 第 3 行列数=5')
    add('N5 出处里程碑不存在', good.replace('CHANGELOG M395', 'CHANGELOG M999'), 'P5 编号 749 出处里程碑 M999')
    add('N6 计数写错', good.replace('OPEN 计数：1', 'OPEN 计数：9'), 'P6 文里写「OPEN 计数：9」')
    add('N7 WONTFIX 无理由书', good.replace(END, '| 749 | WONTFIX | x | CHANGELOG M395 | — | x |\n' + END),
        'P7 编号 749 标 WONTFIX')
    add('N8 无标记', '# 什么都没\n', 'P1 缺 DEFECT_OPEN 标记')
    # M546：清账完成终态（OPEN=0 须显式声明「清账完成」）—— 正控 + 负控
    zero = good.replace('| 749 | OPEN |', '| 749 | FIXED |').replace('OPEN 计数：1', 'OPEN 计数：0')
    add('N9 OPEN=0 未声明终态', zero, 'P6 OPEN 行数 = 0 但没有「清账完成」声明')
    add('正控清账完成终态（OPEN=0 + 声明）', zero.replace('# t\n', '# t\n\n清账完成（M546）\n'), None)

    bad = 0
    for name, text, want in cases:
        v, _ = verify(text, cl, ng)
        if want is None:
            ok = not v
            got = '0 违例' if ok else '意外违例 %s' % v[:2]
        else:
            ok = any(want in x for x in v)
            got = ('命中 %s' % want) if ok else ('**没报** 实得 %s' % v[:3])
        if not ok:
            bad += 1
            print('  ❌ %-28s %s' % (name, got))
        else:
            print('  ✅ %-28s %s' % (name, got))

    # 前提自证：正控基线里确实 3 行 1 个 OPEN —— 负控不是因为表本身是坏的
    v0, st0 = verify(pos, cl, ng)
    prem = (not v0) and st0.get('rows') == 3 and st0['counts'].get('OPEN') == 1
    if not prem:
        bad += 1
        print('  ❌ 前提自证：正控基线 rows/OPEN = %s' % (st0,))
    else:
        print('  ✅ 前提自证：正控基线 rows=3 OPEN=1 且 0 违例')

    print('SELFTEST-%s  (%d 例 · %d 失败)' % ('OK' if bad == 0 else 'FAIL', len(cases) + 1, bad))
    return 0 if bad == 0 else 1


def main():
    if '--self-test' in sys.argv:
        return selftest()
    if not os.path.exists(LEDGER):
        print('❌ 缺 docs/DEFECT_OPEN.md', file=sys.stderr)
        return 3
    text = open(LEDGER, encoding='utf-8').read()
    changelog = open(CHANGELOG, encoding='utf-8').read() if os.path.exists(CHANGELOG) else ''
    nongoals = open(NONGOALS, encoding='utf-8').read() if os.path.exists(NONGOALS) else ''
    if not changelog:
        print('❌ 读不到 CHANGELOG.md ⇒ 判据自身失效', file=sys.stderr)
        return 3
    v, st = verify(text, changelog, nongoals)
    for x in v:
        print('  ❌ %s' % x)
    if v:
        print('DEFECT_OPEN-LEDGER FAIL: %d 违例（表 %d 行 · %s）' % (len(v), st.get('rows', 0), st.get('counts')))
        return 1
    c = st['counts']
    print('  ✅ P1-P7 全过：表 %d 行 · OPEN=%d · BLOCKED=%d · OUT-OF-REPO=%d · WONTFIX=%d · FIXED=%d'
          % (st['rows'], c['OPEN'], c['BLOCKED'], c['OUT-OF-REPO'], c['WONTFIX'], c['FIXED']))
    print('DEFECT_OPEN-LEDGER OK')
    return 0


if __name__ == '__main__':
    sys.exit(main())
