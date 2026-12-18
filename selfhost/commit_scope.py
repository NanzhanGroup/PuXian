#!/usr/bin/env python3
"""selfhost/commit_scope.py —— 提交的「变更面 ⊆ 声明面」检查（M524 · 缺陷 1104 · warn 档）

背景（2026-12-07 实测 · 20261207-D1104-COMMIT-SCOPE/PROPOSAL.md）：
  de2608af（M470）里夹了一处与主题无关的 runtime/runtime.c 改动（删掉一个 R1006 报错），
  没有任何门看「这个提交动了哪些文件 / 是不是它声称做的事」。判据依赖自然语言措辞 ⇒
  实测 20 提交里 ≥1 误报 ⇒ 本工具**只做 warn 档**（不判红），攒 3 个里程碑复算再定红。

规则（v2）：
  R0 固化配套面：CHANGELOG / 基线 / 登记 / ci.yml / golden / bootstrap/ / docs/
  R1 纯版本串改动：该文件 diff 的增删行在抹掉版本号后逐字相同 ⇒ 配套
  R2 里程碑夹具：examples/m<NNN>_* / selfhost/check_m<NNN>* / examples/m<NNN>/，且提交消息含 M<NNN>
  R3 声明面：提交消息（含机器可读 SCOPE: 段）或该提交 CHANGELOG 新增行里出现的文件名

用法：
  commit_scope.py [--repo DIR] [--range RANGE] [--json]
  commit_scope.py --self-test        # 离线夹具（临时 git 仓库）
  --range 缺省 HEAD~20..HEAD
退出码：0（warn 档永不判红）· 3 环境错（不是 git 仓 / git 调用失败）
"""
import json
import os
import re
import subprocess
import sys

ALWAYS_EXACT = {
    'CHANGELOG.md', 'selfhost/gate_time_baseline.tsv', 'selfhost/gates.registry.sh',
    'selfhost/gate_inputs_allow.tsv', '.github/workflows/ci.yml',
    'selfhost/golden/compiler.c', 'selfhost/golden/compiler.bc.dump',
    'selfhost/golden/emitc_freeze.sha', 'selfhost/golden/compiler.fnsha',
}
ALWAYS_PREFIX = ('bootstrap/', 'docs/', 'selfhost/golden/')
FILE_RE = re.compile(r'[A-Za-z0-9_./-]+\.(?:px|c|h|sh|md|tsv|yml|yaml|json|py|go|txt)')
VER_RE = re.compile(r'\b\d+\.\d+\.\d+\b')
SCOPE_LINE_RE = re.compile(r'^\s*SCOPE:\s*(.+)$', re.M)


def git(repo, *a):
    p = subprocess.run(['git', *a], cwd=repo, capture_output=True, text=True)
    if p.returncode != 0:
        raise RuntimeError('git %s → %s' % (' '.join(a), p.stderr.strip()[:200]))
    return p.stdout


def changed(repo, c):
    return [p for p in git(repo, 'show', '--name-only', '--format=', c).splitlines() if p.strip()]


def declared(repo, c):
    body = git(repo, 'show', '-s', '--format=%B', c)
    toks = set(FILE_RE.findall(body))
    for line in git(repo, 'show', c, '--', 'CHANGELOG.md').splitlines():
        if line.startswith('+') and not line.startswith('+++'):
            toks |= set(FILE_RE.findall(line))
    return toks


def ver_only(repo, c, f):
    plus, minus = [], []
    for line in git(repo, 'show', c, '--', f).splitlines():
        if line.startswith('+++') or line.startswith('---'):
            continue
        if line.startswith('+'):
            plus.append(VER_RE.sub('<V>', line[1:]).strip())
        elif line.startswith('-'):
            minus.append(VER_RE.sub('<V>', line[1:]).strip())
    return bool(plus or minus) and sorted(plus) == sorted(minus)


def ms_set(repo, c):
    return set(re.findall(r'[Mm](\d{2,4})', git(repo, 'show', '-s', '--format=%B', c)))


def allowed(repo, f, c, toks, ms):
    if f in ALWAYS_EXACT or f.startswith(ALWAYS_PREFIX):
        return 'R0'
    if ver_only(repo, c, f):
        return 'R1'
    for m in ms:
        if re.match(r'^examples/m' + m + r'_', f) or f.startswith('selfhost/check_m%s' % m) \
                or f.startswith('examples/m%s/' % m):
            return 'R2'
    base = f.rsplit('/', 1)[-1]
    for t in toks:
        if f == t or f.endswith('/' + t) or base == t.rsplit('/', 1)[-1]:
            return 'R3'
    return None


def scan(repo, rng):
    try:
        cs = [c for c in git(repo, 'log', '--format=%H', rng).split() if c]
    except RuntimeError as e:
        print('SCOPE-ENV %s' % e, file=sys.stderr)
        return None
    out = []
    for c in cs:
        toks, ms = declared(repo, c), ms_set(repo, c)
        body = git(repo, 'show', '-s', '--format=%B', c)
        viol = [f for f in changed(repo, c) if not allowed(repo, f, c, toks, ms)]
        out.append({
            'commit': c, 'short': c[:8],
            'subj': git(repo, 'log', '-1', '--format=%s', c).strip()[:80],
            'violations': viol,
            'has_scope_line': bool(SCOPE_LINE_RE.search(body)),
        })
    return out


def self_test():
    import shutil
    import tempfile
    w = tempfile.mkdtemp(prefix='cscope.')
    ok = fail = 0

    def rep(cond, name):
        nonlocal ok, fail
        if cond:
            ok += 1
            print('  PASS ' + name)
        else:
            fail += 1
            print('  FAIL ' + name)

    try:
        r = os.path.join(w, 'r')
        os.makedirs(r)

        def g(*a):
            subprocess.run(['git', *a], cwd=r, capture_output=True, text=True, check=True)

        g('init', '-q')
        g('config', 'user.email', 't@t.invalid')
        g('config', 'user.name', 't')
        os.makedirs(os.path.join(r, 'runtime'))
        os.makedirs(os.path.join(r, 'examples', 'm524_x'))
        os.makedirs(os.path.join(r, 'tools'))
        with open(os.path.join(r, 'runtime', 'runtime.c'), 'w') as fh:
            fh.write('int a = 1;\n')
        with open(os.path.join(r, 'tools', 'px'), 'w') as fh:
            fh.write('SELFHOST_VER="0.2.523"\n')
        with open(os.path.join(r, 'examples', 'm524_x', 'verify.sh'), 'w') as fh:
            fh.write('#!/bin/sh\necho ok\n')
        with open(os.path.join(r, 'CHANGELOG.md'), 'w') as fh:
            fh.write('# c\n')
        g('add', '-A')
        g('commit', '-qm', 'init')

        # C1 真阳：动 runtime/runtime.c 但消息与 CHANGELOG 都没提它
        with open(os.path.join(r, 'runtime', 'runtime.c'), 'w') as fh:
            fh.write('int a = 2;\n')
        g('commit', '-qam', 'M524：做点别的')
        c1 = git(r, 'rev-parse', 'HEAD').strip()

        # C2 正控 R3：同一改动，消息里点了文件名
        with open(os.path.join(r, 'runtime', 'runtime.c'), 'w') as fh:
            fh.write('int a = 3;\n')
        g('commit', '-qam', 'M524：改 runtime/runtime.c 一处')
        c2 = git(r, 'rev-parse', 'HEAD').strip()

        # C3 正控 R0：只动基线表
        os.makedirs(os.path.join(r, 'selfhost'), exist_ok=True)
        with open(os.path.join(r, 'selfhost', 'gate_time_baseline.tsv'), 'w') as fh:
            fh.write('g\t1\tOK\tx\n')
        g('add', '-A')
        g('commit', '-qm', 'M524：回灌')
        c3 = git(r, 'rev-parse', 'HEAD').strip()

        # C4 正控 R1：纯版本串改动
        with open(os.path.join(r, 'tools', 'px'), 'w') as fh:
            fh.write('SELFHOST_VER="0.2.524"\n')
        g('commit', '-qam', 'M524：bump')
        c4 = git(r, 'rev-parse', 'HEAD').strip()

        # C5 正控 R2：里程碑夹具（消息含 M524）
        with open(os.path.join(r, 'examples', 'm524_x', 'verify.sh'), 'a') as fh:
            fh.write('echo ok2\n')
        g('commit', '-qam', 'M524：门')
        c5 = git(r, 'rev-parse', 'HEAD').strip()

        res = {x['commit']: x for x in scan(r, 'HEAD~5..HEAD')}
        rep(bool(res[c1]['violations']) and 'runtime/runtime.c' in res[c1]['violations'],
            'C1 真阳：未声明的 runtime/runtime.c 改动 ⇒ 判越界')
        rep(not res[c2]['violations'], 'C2 正控 R3：消息点名文件 ⇒ 放行')
        rep(not res[c3]['violations'], 'C3 正控 R0：基线表 ⇒ 放行')
        rep(not res[c4]['violations'], 'C4 正控 R1：纯版本串 ⇒ 放行')
        rep(not res[c5]['violations'], 'C5 正控 R2：m524 夹具 ⇒ 放行')
        rep(not res[c2]['has_scope_line'], 'C6 SCOPE: 段缺失可被识别（warn）')
    except Exception as e:  # noqa
        fail += 1
        print('  FAIL 夹具异常：%r' % (e,))
    finally:
        shutil.rmtree(w, ignore_errors=True)
    print('COMMIT-SCOPE-SELFTEST pass=%d fail=%d' % (ok, fail))
    return 0 if fail == 0 else 1


def main():
    repo, rng, as_json = None, 'HEAD~20..HEAD', False
    argv = sys.argv[1:]
    if '--self-test' in argv:
        sys.exit(self_test())
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == '--repo' and i + 1 < len(argv):
            repo = argv[i + 1]
            i += 2
            continue
        if a == '--range' and i + 1 < len(argv):
            rng = argv[i + 1]
            i += 2
            continue
        if a == '--json':
            as_json = True
            i += 1
            continue
        if a in ('-h', '--help'):
            print(__doc__)
            sys.exit(0)
        print('未知参数: %s' % a, file=sys.stderr)
        sys.exit(3)
    if repo is None:
        p = subprocess.run(['git', 'rev-parse', '--show-toplevel'], capture_output=True, text=True)
        if p.returncode != 0:
            print('SCOPE-ENV 不是 git 仓（%s）' % p.stderr.strip()[:120], file=sys.stderr)
            sys.exit(3)
        repo = p.stdout.strip()
    res = scan(repo, rng)
    if res is None:
        sys.exit(3)
    if as_json:
        print(json.dumps(res, ensure_ascii=False))
    else:
        print('扫描 %d 个提交（%s）' % (len(res), rng))
        bad = [x for x in res if x['violations']]
        for x in bad:
            print('  WARN %s %s' % (x['short'], x['subj']))
            for f in x['violations'][:8]:
                print('       未声明：%s' % f)
            if len(x['violations']) > 8:
                print('       …（共 %d 项）' % len(x['violations']))
        print('SCOPE-SCAN commits=%d violated=%d warn-only' % (len(res), len(bad)))
    sys.exit(0)


if __name__ == '__main__':
    main()
