#!/usr/bin/env bash
# m462_strings_mem（缺陷 1034 · M462）· 反转 / 字符集裁剪 / 补齐 的原语对拍（三轨 + 负控 + 性能锚点）
#   用法：bash examples/m462_strings_mem/verify.sh
#   说明：本门已登记进 selfhost/gates.registry.sh + .github/workflows/ci.yml；
#         surface.px 是 selfhost/check_native_coverage.py 的消费面语料
#         （新 native str_reverse_utf8 / str_trim_set 必须被 .px 直接触碰）。
set -u
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
W="$(mktemp -d /tmp/m462_strmem.XXXXXX)"
trap 'rm -rf "$W"; rm -rf "$DIR/build"' EXIT
PASS=0; FAIL=0
ok(){ echo "  ✅ $1"; PASS=$((PASS+1)); }
bad(){ echo "  ❌ $1"; FAIL=$((FAIL+1)); }

echo "══ m462_strings_mem · 旧逐字符实现 vs 新 runtime 原语 ══"

# ① 解释轨
if "$ROOT/tools/px" run "$DIR/equiv.px" > "$W/i.log" 2>&1 && grep -q "fail=0" "$W/i.log"; then
  ok "解释轨 $(grep -o 'cases=[0-9]* fail=0' "$W/i.log" | tail -1)"
else
  bad "解释轨（$(tail -1 "$W/i.log" 2>/dev/null)）"
fi

# ② VM 轨（px build 默认）
rm -rf "$DIR/build"
if ( cd "$W" && "$ROOT/tools/px" build "$DIR/equiv.px" > "$W/vm_build.log" 2>&1 ); then
  if "$DIR/build/equiv" > "$W/vm.log" 2>&1 && grep -q "fail=0" "$W/vm.log"; then
    ok "VM 轨 $(grep -o 'cases=[0-9]* fail=0' "$W/vm.log" | tail -1)"
  else
    bad "VM 轨运行（$(tail -1 "$W/vm.log" 2>/dev/null)）"
  fi
else
  bad "VM 轨构建（$(tail -2 "$W/vm_build.log" 2>/dev/null)）"
fi

# ③ C 轨
rm -rf "$DIR/build"
if ( cd "$W" && PX_BUILD_ENGINE=c "$ROOT/tools/px" build "$DIR/equiv.px" > "$W/c_build.log" 2>&1 ); then
  if "$DIR/build/equiv" > "$W/c.log" 2>&1 && grep -q "fail=0" "$W/c.log"; then
    ok "C 轨 $(grep -o 'cases=[0-9]* fail=0' "$W/c.log" | tail -1)"
  else
    bad "C 轨运行（$(tail -1 "$W/c.log" 2>/dev/null)）"
  fi
else
  bad "C 轨构建（$(tail -2 "$W/c_build.log" 2>/dev/null)）"
fi

# ④ 负控（把 trim_chars 当「只裁左」⇒ 必须红，且红的正是 trim_chars）
rm -rf "$DIR/build"
if ( cd "$W" && "$ROOT/tools/px" build "$DIR/equiv.px" > /dev/null 2>&1 ); then
  if "$DIR/build/equiv" --neg > "$W/neg.log" 2>&1; then
    bad "负控未红（篡改期望后仍 rc=0 ⇒ 判据没牙）"
  else
    if grep -q "FAIL trim_chars" "$W/neg.log"; then
      ok "负控判红 $(grep -c 'FAIL trim_chars' "$W/neg.log") 例（点的正是 trim_chars）"
    else
      bad "负控判红但不是 trim_chars（$(tail -1 "$W/neg.log" 2>/dev/null)）"
    fi
  fi
else
  bad "负控构建"
fi

# ⑤ 直接触碰 native（消费面语料；同时是 check_native_coverage 的输入）
rm -rf "$DIR/build"
if ( cd "$W" && "$ROOT/tools/px" build "$DIR/surface.px" > "$W/s_build.log" 2>&1 ); then
  if "$DIR/build/surface" > "$W/s.log" 2>&1 && grep -q "surface fail=0" "$W/s.log"; then
    ok "native 直面（surface.px）9 条真值"
  else
    bad "native 直面（$(tail -1 "$W/s.log" 2>/dev/null)）"
  fi
else
  bad "native 直面构建（$(tail -2 "$W/s_build.log" 2>/dev/null)）"
fi

# ⑥ 性能锚点：8KB 串反转 + 全裁 200 轮的对象数（旧实现 ≈1.6M+1.6M；上限 20000）
cat > "$W/perf.px" <<'PX'
import std.strings
def main():
    var unit = "0123456789abcdefghij"
    var s = ""
    var i = 0
    while i < 400:
        s += unit
        i += 1
    var sink = 0
    i = 0
    while i < 200:
        var r = str_reverse(s)
        sink += len(r)
        var t = trim_chars(s, "0123456789")
        sink += len(t)
        i += 1
    print("perf sink=" + str(sink))
main()
PX
if ( cd "$W" && "$ROOT/tools/px" build "$W/perf.px" > "$W/p_build.log" 2>&1 ); then
  NET=$(PX_GC_ALLOC_STATS=1 "$W/build/perf" 2>&1 | grep -o 'total=[0-9]*' | head -1 | cut -d= -f2)
  if [ -n "${NET:-}" ] && [ "$NET" -le 20000 ]; then
    ok "性能锚点：200 轮反转 + 全裁总对象 ${NET} ≤ 20000（旧实现约 320 万）"
  else
    bad "性能锚点：总对象 ${NET:-未取到} > 20000（疑似退回逐字符实现）"
  fi
else
  bad "性能锚点构建（$(tail -2 "$W/p_build.log" 2>/dev/null)）"
fi

echo "── PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
