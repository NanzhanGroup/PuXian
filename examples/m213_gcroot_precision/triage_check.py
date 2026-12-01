#!/usr/bin/env python3
# M213 ③ 分诊判据（M456 重建：按 (函数, 受害者) 配对登记 + 4 道内部负控）
# 用法：python3 triage_check.py <tri_loose.json> <tri_tight.json>
# 退出码：0 分诊可用且负控全红 / 1 判据不符
import copy, json, sys
lo = json.load(open(sys.argv[1], encoding='utf-8'))['findings']
ti = json.load(open(sys.argv[2], encoding='utf-8'))['findings']

# ⚠️ M456（缺陷 1010 · 2026-12-01）：判据从「按触发点名」改成「按 (函数, 受害者) 配对」。
#   为什么：M456 在 runtime_route.c 的限流块里，把 px_client_ip_of(...) 插在 px_rate_limit_try 之前
#   （GA-2 统一客户端 IP 解析）⇒ loose 档同一受害面 (px_route_try_dispatch · handler) 的
#   conservative 触发点从 px_rate_limit_try( 变成排在前面的 px_client_ip_of(。
#   语义没变（受害者仍是 handler，来自全局 g_routes[i].handler ⇒ 本就是 GC 根，m206 §① 已判假阳），
#   变的只是「最先撞上哪个分配入口」⇒ 旧判据按名字卡 ⇒ 误判成「分诊失效」。
#   ⇒ 允许集改成按**配对**登记，且每项写明为什么这是过近似而不是真缺陷；
#     未登记的配对、以及 tight 档没把 conservative 换成 precise 的，照样 FAIL（没放宽成「什么都行」）。
ALLOW = {
    # (文件 basename, 函数, 受害者): (允许的 conservative 触发点前缀, 理由)
    ('runtime_route.c', 'px_route_try_dispatch', 'handler'):
        (('px_client_ip_of(', 'px_rate_limit_try('),
         '受害者 handler 来自全局 g_routes[i].handler（R-B 全局根可达）；触发点是过近似（缺陷 295 族），'
         'm206 BASELINE.tsv §① ARCHIVE 已判假阳；M456 把 px_client_ip_of 插到 px_rate_limit_try 之前'),
    ('runtime.c', 'http_conn_worker', 'fr'):
        (('http_send_resp(',),
         'M435 让 px_http_build_response → px_hdr_append 成为触发点；fr/fs 在 http_pend_take 的'
         ' gc_block_stop 临界区里 push_keep2 入根栈（M436 已在 BASELINE §① 登记为静态模型缺口）'),
    ('runtime.c', 'http_conn_worker', 'fs'):
        (('http_send_resp(',), '同上（同一条候选的第二个受害者）'),
}

def index(findings):
    """(file, func, victim) → (trigger, trigger_kind)"""
    out = {}
    for f in findings:
        for v in f.get('victims') or []:
            out[(f['file'].rsplit('/', 1)[-1], f['func'], v['name'])] = (f['trigger'], f.get('trigger_kind'))
    return out

def run(lo_f, ti_f):
    errs = []
    klo, kti = index(lo_f), index(ti_f)
    cons = {k: v for k, v in klo.items() if v[1] == 'conservative'}
    if not cons:
        errs.append("loose 档**没有任何** conservative 候选 ⇒ 分诊失效或过近似已消失")
    for k, (trig, _kind) in sorted(cons.items()):
        if k not in ALLOW:
            errs.append("conservative 候选出乎意料：%s · %s() （未在允许集登记，判据不认「什么都行」）"
                        % ('/'.join(k[:2]), trig))
            continue
        pre, why = ALLOW[k]
        if not trig.startswith(pre):
            errs.append("conservative 触发点与登记不符：%s · %s（登记 %s；%s）"
                        % ('/'.join(k[:2]), trig, '/'.join(pre), why))
        # tight 档必须把它降级成 precise（或整条消失）—— 这是「档位确实生效」的实证
        t = kti.get(k)
        if t is not None and t[1] != 'precise':
            errs.append("tight 档对 %s 仍是 %s（%s）⇒ 档位没生效"
                        % ('/'.join(k[:2]), t[1], t[0]))
    return errs, klo, kti, cons

def report(tag, errs):
    print("%s：%s" % (tag, "PASS" if not errs else "FAIL"))
    for e in errs:
        print("   " + e)

# ── ① 真数据 ──
errs, klo, kti, cons = run(lo, ti)
print("loose 候选 %d（precise %d / conservative %d）· tight 候选 %d"
      % (len(lo), len(klo) - len(cons), len(cons), len(ti)))
print("PASS" if not errs else "FAIL")
for e in errs:
    print("   " + e)
real_ok = not errs

# ── ② 负控（判据有牙 · 各自独立判红）──
neg = []
# NC-1 未登记的 conservative 配对 ⇒ 必须 FAIL
d = copy.deepcopy(lo)
d.append({'file': 'runtime/runtime_route.c', 'func': 'px_route_try_dispatch', 'line': 1,
          'trigger': 'px_bogus_alloc(', 'trigger_kind': 'conservative',
          'victims': [{'name': 'handler', 'line': 1, 'glob': False}]})
e1, _, _, _ = run(d, ti)
neg.append(("NC-1 未登记配对", bool(e1)))
# NC-2 已登记配对换成未登记触发点 ⇒ 必须 FAIL（不许「名字随便换」）
d = copy.deepcopy(lo)
for f in d:
    if f.get('func') == 'px_route_try_dispatch' and f.get('trigger_kind') == 'conservative':
        f['trigger'] = 'px_swapped_alloc('
e2, _, _, _ = run(d, ti)
neg.append(("NC-2 触发点被换", bool(e2)))
# NC-3 tight 档不降级（原样抄 loose）⇒ 必须 FAIL（档位判据有牙）
e3, _, _, _ = run(lo, copy.deepcopy(lo))
neg.append(("NC-3 tight 不降级", bool(e3)))
# NC-4 撤掉全部 conservative ⇒ 必须 FAIL（「分诊面为空」不能算绿）
d = [f for f in lo if f.get('trigger_kind') != 'conservative']
e4, _, _, _ = run(d, ti)
neg.append(("NC-4 分诊面为空", bool(e4)))

for tag, killed in neg:
    print("   %s %s：%s" % ("✅" if killed else "❌", tag,
                            "判红（有牙）" if killed else "**未判红 ⇒ 判据失牙**"))
if not all(k for _, k in neg):
    real_ok = False
print("TRIAGE=%s" % ("PASS" if real_ok else "FAIL"))
sys.exit(0 if real_ok else 1)
