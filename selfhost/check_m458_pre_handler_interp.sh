#!/usr/bin/env bash
# ============================================================
# selfhost/check_m458_pre_handler_interp.sh —— pre_handler 三轨一致（M458 · 缺陷 1013）
# ------------------------------------------------------------
# 病史（晨曦 2026-12-01 19:29 报 · 本机已复现）：
#   px run（解释轨）里 opts{pre_handler: fn} 直接 R1002「实收类型 dict」，而
#   px run --fast 与 px build 产物都正常（/secret/a.css 403）。
#   根因两处：
#     ① runtime_ffi.c 的 bi_ffi_call 只桥**顶层参数**：opts 是顶层 dict 不用桥，
#        里面的 {"__ufn__":…} 包装值原样漏给 native ⇒ 校验把它当 dict；
#     ② px_opt_typename 是另一份实现，没跟上 M234 给 px_type_name 加的标记映射
#        ⇒ 同一个函数值，一份实现说 function、另一份说 dict。
#   修法：opts 的**函数类取值处**做定点桥接（px_opt_hook_value → bi_interp_bridge），
#        两份 typename 对齐。**不做 bi_ffi_call 递归**（语言契约面，须单独立项）。
#
# 判据：
#   C1 静态锚点：两处 pre_handler 取值都过 px_opt_hook_value（计数=2）
#   C2 静态锚点：px_opt_typename 认 __ufn__/__builtin__ 为 function（与 px_type_name 同口径）
#   C3 解释轨：type()=function · /secret/a.css=403+denied-by-pre · /a.css=200
#   C4 --fast 轨：同上
#   C5 build 产物：同上（三轨同语义）
#   N1 测试侧负控：把 C3 的期望 403 改成 200 ⇒ 必红，且红点必须点名 C3
#   N2 前提自证：三轨都真的起了服务并收到过 200（不是「连不上也算过」）
# 退出码：0 全过 / 1 有违例 / 3 环境不成立
# ============================================================
set -uo pipefail
cd "$(cd "$(dirname "$0")/.." && pwd)"
PX="./tools/px"
PASS=0; FAIL=0
ok()  { echo "  ✅ $1"; PASS=$((PASS+1)); }
bad() { echo "  ❌ $1"; FAIL=$((FAIL+1)); }
NEED_C3_EXPECT="${M458_C3_EXPECT:-403}"

echo "=== m458_pre_handler_interp · pre_handler 三轨一致（缺陷 1013）==="
[ -f "$PX" ] || { echo "❌ 环境不成立：$PX 不存在" >&2; exit 3; }
command -v curl >/dev/null 2>&1 || { echo "❌ 环境不成立：缺 curl" >&2; exit 3; }

# ── C1 / C2 静态锚点 ──
N_HOOK="$(grep -c 'px_opt_hook_value(px_dict_get(args\[3\], "pre_handler"))' runtime/runtime.c || true)"
[ "$N_HOOK" -eq 2 ] && ok "C1a 两处 pre_handler 取值都过 px_opt_hook_value（计数=$N_HOOK）" \
                    || bad "C1a pre_handler 取值点归一化计数=$N_HOOK（期望 2：校验处 + 登记处）"
grep -q 'px_opt_hook_value' runtime/runtime.c && ok "C1b 桥接辅助函数在场" || bad "C1b 缺 px_opt_hook_value"
grep -q '__ufn__' <(sed -n '/^static const char\* px_opt_typename/,/^}/p' runtime/runtime.c) \
    && ok "C2 px_opt_typename 认函数包装为 function（与 px_type_name 同口径）" \
    || bad "C2 px_opt_typename 没跟上函数包装映射（函数仍会被报成 dict）"

# ── 夹具 ──
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
mkdir -p "$W/www/secret"
printf 'a\n' > "$W/www/a.css"
printf 's\n' > "$W/www/secret/a.css"
PORT=$(( 20000 + $$ % 20000 ))
cat > "$W/probe.px" <<EOF
def guard(req):
    if contains(req["path"], "/secret"):
        return {"status": 403, "body": "denied-by-pre"}
    return null
def main():
    o = {"pre_handler": guard}
    write_file("$W/type.txt", type(o["pre_handler"]))
    px_serve($PORT, "$W/www", 20000, o)
EOF

wait_port() { # $1=port → 最多 60s（M537 轮8：原 8s 在 16 分片同跑时不够 —— --fast 首跑要现场编译，8s 内起不来 ⇒ C4 假红）
    local i=0
    while [ $i -lt 600 ]; do
        curl -s -o /dev/null -m 1 "http://127.0.0.1:$1/a.css" && return 0
        i=$((i+1)); sleep 0.1
    done
    return 1
}

# run_track <名字> <命令...>：跑一条轨，产出 T_CODE_SECRET / T_CODE_A / T_BODY_SECRET / T_TYPE
run_track() {
    local name="$1"; shift
    local log="$W/$name.log"
    rm -f "$W/type.txt"
    ( cd "$W" && "$@" >"$log" 2>&1 ) &
    local pid=$!
    if ! wait_port "$PORT"; then
        echo "    ($name 端口未起，日志：$(tail -2 "$log" | tr '\n' ' '))"
        kill -9 $pid 2>/dev/null; wait $pid 2>/dev/null
        T_CODE_SECRET=000; T_CODE_A=000; T_BODY_SECRET=""; T_TYPE=""
        return 1
    fi
    T_CODE_SECRET="$(curl -s -o "$W/b1" -w '%{http_code}' -m 3 "http://127.0.0.1:$PORT/secret/a.css")"
    T_CODE_A="$(curl -s -o /dev/null -w '%{http_code}' -m 3 "http://127.0.0.1:$PORT/a.css")"
    T_BODY_SECRET="$(cat "$W/b1")"
    T_TYPE="$(cat "$W/type.txt" 2>/dev/null)"
    # 收尾：① 按夹具路径杀 ② **按端口杀真正的监听者**（--fast 的产物 cmdline 是
    #   .runcache/<key>/prog，不含夹具路径 ⇒ 只按路径杀会漏，wait 会永久阻塞）
    #   ③ 关掉父壳并 wait 收尸。
    pkill -9 -f "$W" 2>/dev/null
    if command -v ss >/dev/null 2>&1; then
        local lpid
        lpid="$(ss -ltnp 2>/dev/null | awk -v p=":$PORT" '$4 ~ p' | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2)"
        [ -n "${lpid:-}" ] && kill -9 "$lpid" 2>/dev/null
    fi
    kill -9 $pid 2>/dev/null
    local w=0
    while [ $w -lt 30 ] && curl -s -o /dev/null -m 1 "http://127.0.0.1:$PORT/a.css"; do
        w=$((w+1)); sleep 0.1
    done
    wait $pid 2>/dev/null
    return 0
}

track_assert() { # $1=轨名（C3/C4/C5 的标签）
    local tag="$1"
    local exp="$NEED_C3_EXPECT"
    [ "$T_TYPE" = "function" ] && ok "$tag type()=function（修前是 dict / R1002）" \
                               || bad "$tag type()=$T_TYPE（期望 function）"
    [ "$T_CODE_SECRET" = "$exp" ] && ok "$tag /secret/a.css=$exp" \
                                  || bad "$tag /secret/a.css=$T_CODE_SECRET（期望 $exp）"
    if [ "$exp" = "403" ]; then
        [ "$T_BODY_SECRET" = "denied-by-pre" ] && ok "$tag 403 来自 pre_handler（body=denied-by-pre）" \
                                              || bad "$tag 403 body=$T_BODY_SECRET（期望 denied-by-pre ⇒ 证明是钩子拦的，不是别的原因）"
    fi
    [ "$T_CODE_A" = "200" ] && ok "$tag /a.css=200（钩子 null 继续，不误拦）" \
                            || bad "$tag /a.css=$T_CODE_A（期望 200）"
}

# ── C3 解释轨 ──
if run_track interp bash "$OLDPWD/$PX" run "$W/probe.px"; then
    track_assert "C3[interp]"
else
    bad "C3[interp] 服务没起来（解释轨仍不可用）"
fi
T_C3_OK="$T_CODE_A"

# ── C4 --fast 轨 ──
if run_track fast bash "$OLDPWD/$PX" run --fast "$W/probe.px"; then
    track_assert "C4[fast]"
else
    bad "C4[fast] 服务没起来"
fi

# ── C5 build 产物 ──
( cd "$W" && bash "$OLDPWD/$PX" build probe.px >"$W/build.log" 2>&1 )
if [ -x "$W/build/probe" ]; then
    if run_track built "$W/build/probe"; then track_assert "C5[build]"; else bad "C5[build] 产物起不来"; fi
else
    bad "C5[build] 编译没出产物：$(tail -2 "$W/build.log" | tr '\n' ' ')"
fi

# ── N2 前提自证：三轨都真的收到过 200 ──
[ "$T_C3_OK" = "200" ] && ok "N2 前提自证：解释轨真的响应过 200（判据不是「连不上也算过」）" \
                       || bad "N2 前提不成立：解释轨没响应过 200"

# ── N1 测试侧负控：把 C3/C4/C5 的期望 403 改成 200 ⇒ 必红，且红点必须点名 ──
if [ -z "${M458_NO_SELFTEST:-}" ]; then
    nout="$(M458_NO_SELFTEST=1 M458_C3_EXPECT=200 bash "$0" 2>&1)"; nrc=$?
    if [ "$nrc" -ne 0 ] && grep -q '❌ C3\[interp\] /secret/a.css=403' <<< "$nout"; then
        ok "N1 负控：期望改成 200 后当场变红且点名 C3（判据有牙）"
    else
        bad "N1 负控失效：期望改成 200 后 rc=$nrc 或红点不在 C3 ⇒ 判据可能是空转"
    fi
fi

echo "---"
echo "m458_pre_handler_interp: ${PASS}P / ${FAIL}F"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
