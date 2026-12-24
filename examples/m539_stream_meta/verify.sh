#!/usr/bin/env bash
# ============================================================
# m539_stream_meta —— http_get_stream headers / Range / on_headers（缺陷 1024 · M539）
# ------------------------------------------------------------
# 病史（修前 runtime.c）：bi_http_get_stream 只能发固定四行请求头（Host/UA/Connection），
#   加不了 Range / 条件头；响应状态码与响应头完全不可见 ⇒ 断点续传 / 内容类型判断做不了。
# 修法（M539）：opts.headers（dict 附加请求头）· opts.range（Range 便利键）·
#   opts.on_headers(fn(status, headers))（头部解析完、body 前回调；返回 false 中止）。
#   2 参 / 3 参旧调用零变化。
# 判据：
#   C1 opts.range ⇒ 206 + Content-Range · C2 opts.headers{Range} 等价 · C3 负控 无 Range ⇒ 200 无 Content-Range ·
#   C4 on_headers 拿到普通响应头 · C5 on_headers 返回 false ⇒ 中止（body 0 字节） ·
#   C6 两参回归 · C7 同名响应头 ", " 合并 · C8 opts.headers 真发到对端（回显）
#   E1 headers 非 dict ⇒ R1002 · E2 range 非 str ⇒ R1002 · E3 on_headers 非函数 ⇒ R1002
#   S1/S2 静态守卫：runtime.c 里 on_headers / extra_headers 代码在位（修前件必红）
# 用法：./examples/m539_stream_meta/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m539_stream_meta
TMP=$(mktemp -d /tmp/m539_stream.XXXXXX)
trap 'rm -rf "$TMP"; rm -rf "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

PORT=$((20000 + RANDOM % 30000))
rm -rf "$ROOT/$D/build"
if ( cd "$TMP" && "$PX" build "$ROOT/$D/stream_meta.px" > "$TMP/build.log" 2>&1 ); then
  ok "B1 构建 stream_meta"
else
  bad "B1 构建失败：$(tail -5 "$TMP/build.log" | tr '\n' ' ')"
  echo "════ PASS=$pass FAIL=$fail ════"; exit 1
fi

timeout 60 "$ROOT/$D/build/stream_meta" "$PORT" > "$TMP/out" 2>&1
RC=$?
sed 's/^/   /' "$TMP/out"
[ "$RC" = 0 ] && ok "R1 探针 rc=0" || bad "R1 探针 rc=$RC（tail: $(tail -1 "$TMP/out")）"

for c in C1 C2 C3 C4 C5 C6 C7 C8; do
  if grep -qE "^${c} true" "$TMP/out"; then ok "$c 绿"; else bad "$c 红（$(grep -E "^${c} " "$TMP/out" | head -1)）"; fi
done

echo "── E1/E2/E3 opts 类型契约（响亮 R1002，不静默忽略）──"
cat > "$TMP/e1.px" <<'PXEOF'
def on_chunk(c):
    return true
let r = http_get_stream("http://127.0.0.1:1/x", on_chunk, {"headers": 42})
PXEOF
cat > "$TMP/e2.px" <<'PXEOF'
def on_chunk(c):
    return true
let r = http_get_stream("http://127.0.0.1:1/x", on_chunk, {"range": 42})
PXEOF
cat > "$TMP/e3.px" <<'PXEOF'
def on_chunk(c):
    return true
let r = http_get_stream("http://127.0.0.1:1/x", on_chunk, {"on_headers": 42})
PXEOF
for e in e1 e2 e3; do
  if ( cd "$TMP" && "$PX" build "$TMP/$e.px" > "$TMP/$e.build.log" 2>&1 ); then
    OUT=$(timeout 20 "$TMP/build/$e" 2>&1); ERC=$?
    if [ "$ERC" != 0 ] && grep -q 'R1002' <<< "$OUT"; then
      ok "$e 契约响亮 rc=$ERC"
    else
      bad "$e 应 R1002，实得 rc=$ERC out=[$(printf '%s' "$OUT" | tail -1)]"
    fi
  else
    bad "$e 构建失败：$(tail -2 "$TMP/$e.build.log" | tr '\n' ' ')"
  fi
done

echo "── 静态守卫（修前件必红）──"
grep -q 'opts.on_headers' "$ROOT/runtime/runtime.c" \
  && ok "S1 runtime.c 有 on_headers 契约" || bad "S1 runtime.c 缺 on_headers 契约"
grep -q 'px_extra_hdr_add(extra_headers, 4096, &hdr_off, "Range"' "$ROOT/runtime/runtime.c" \
  && ok "S2 runtime.c 有 Range 便利键" || bad "S2 runtime.c 缺 Range 便利键"

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M539-STREAM-META-OK"; exit 0; }
echo "M539-STREAM-META-RED"; exit 1
