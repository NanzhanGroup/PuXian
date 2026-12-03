#!/usr/bin/env bash
# M460（缺陷 1035）· URL 编解码原语冒烟（四轨一致：VM 轨 / C 轨 / 解释轨）
#   用法：bash examples/m460_url_codec/verify.sh
#   说明：本门**未注册**进 gates.registry.sh（避免加 CI 时长）；它是本缺陷的常驻回归夹具，
#        改动 runtime 的 url_* / str_split_once 或 stdlib/url.px 时手动跑一遍。
#   surface.px 同时是 selfhost/check_native_coverage.py 的消费面语料（新 native 必须有语料）。
set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
W="$(mktemp -d /tmp/m460_url.XXXXXX)"
trap 'rm -rf "$W"' EXIT
PASS=0; FAIL=0
ok(){ echo "  ✅ $1"; PASS=$((PASS+1)); }
bad(){ echo "  ❌ $1"; FAIL=$((FAIL+1)); }

echo "══ m460_url_codec · 4 个 native 原语冒烟 ══"

# ① 解释轨（bootstrap/pxi）
if "$ROOT/tools/px" run "$DIR/surface.px" > "$W/i.log" 2>&1 && grep -q "10/10" "$W/i.log"; then
  ok "解释轨 10/10"
else
  bad "解释轨（$(tail -1 "$W/i.log" 2>/dev/null)）"
fi

# ② VM 轨（px build 默认）
#   ⚠️ tools/px 把产物放在**入口源文件同目录**的 build/<名>（-o 只影响提示文案）
if ( cd "$W" && "$ROOT/tools/px" build "$DIR/surface.px" > "$W/vm_build.log" 2>&1 ); then
  if "$DIR/build/surface" > "$W/vm.log" 2>&1 && grep -q "10/10" "$W/vm.log"; then ok "VM 轨 10/10"; else bad "VM 轨运行（$(tail -1 "$W/vm.log")）"; fi
else
  bad "VM 轨构建（$(tail -2 "$W/vm_build.log")）"
fi

# ③ C 轨（PX_BUILD_ENGINE=c）
rm -rf "$DIR/build"
if ( cd "$W" && PX_BUILD_ENGINE=c "$ROOT/tools/px" build "$DIR/surface.px" > "$W/c_build.log" 2>&1 ); then
  if "$DIR/build/surface" > "$W/c.log" 2>&1 && grep -q "10/10" "$W/c.log"; then ok "C 轨 10/10"; else bad "C 轨运行（$(tail -1 "$W/c.log")）"; fi
else
  bad "C 轨构建（$(tail -2 "$W/c_build.log")）"
fi

# ④ stdlib 出口（import std.url 后同一批断言走导出函数）
cat > "$W/spec.px" <<'PX'
import std.url
def main():
    var ok = 0
    if url_query_escape("a b/c:d~") == "a+b%2Fc%3Ad~":
        ok += 1
    if url_path_escape("a b/c:d") == "a%20b%2Fc:d":
        ok += 1
    if url_query_unescape("a+b%2Fc") == "a b/c":
        ok += 1
    if url_query_unescape_keep_q("a+b") == "a+b":
        ok += 1
    print("stdlib: " + str(ok) + "/4")
    if ok != 4:
        exit(1)
    exit(0)
main()
PX
if ( cd "$W" && "$ROOT/tools/px" build "$W/spec.px" > "$W/s_build.log" 2>&1 ); then
  if "$W/build/spec" > "$W/s.log" 2>&1 && grep -q "4/4" "$W/s.log"; then ok "stdlib 出口 4/4"; else bad "stdlib 出口（$(tail -1 "$W/s.log")）"; fi
else
  bad "stdlib 出口构建（$(tail -2 "$W/s_build.log")）"
fi

echo "── PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
