#!/usr/bin/env bash
# m461_strings_loc（缺陷 1039 · M461）· 子串定位/计数原语对拍（解释轨 / VM 轨 / C 轨 + 负控）
#   用法：bash examples/m461_strings_loc/verify.sh
#   说明：本门已登记进 selfhost/gates.registry.sh + .github/workflows/ci.yml；
#         equiv.px 同时是 selfhost/check_native_coverage.py 的消费面语料
#         （新 native str_index_of_from / str_last_index_of / str_count 必须被 .px 语料触碰）。
set -u
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
W="$(mktemp -d /tmp/m461_strloc.XXXXXX)"
trap 'rm -rf "$W"; rm -rf "$DIR/build"' EXIT
PASS=0; FAIL=0
ok(){ echo "  ✅ $1"; PASS=$((PASS+1)); }
bad(){ echo "  ❌ $1"; FAIL=$((FAIL+1)); }

echo "══ m461_strings_loc · 旧逐位置切片 vs 新 runtime 原语（3048 例） ══"

# ① 解释轨（bootstrap/pxi，M461 起名册含三个新 native）
if "$ROOT/tools/px" run "$DIR/equiv.px" > "$W/i.log" 2>&1 && grep -q "fail=0" "$W/i.log"; then
  ok "解释轨 $(grep -o 'cases=[0-9]* fail=0' "$W/i.log" | tail -1)"
else
  bad "解释轨（$(tail -1 "$W/i.log" 2>/dev/null)）"
fi

# ② VM 轨（px build 默认；产物落在入口源文件同目录 build/）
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

# ③ C 轨（PX_BUILD_ENGINE=c）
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

# ④ 负控：把 last_index_of 当「首次命中」⇒ 必须红（判据有牙）
if "$DIR/build/equiv" --neg > "$W/neg.log" 2>&1; then
  bad "负控未红（篡改期望后仍 rc=0 ⇒ 判据没牙）"
else
  if grep -q "FAIL last_index_of" "$W/neg.log"; then
    ok "负控判红 $(grep -c 'FAIL last_index_of' "$W/neg.log") 例（点的正是 last_index_of）"
  else
    bad "负控判红但不是 last_index_of（$(tail -1 "$W/neg.log" 2>/dev/null)）"
  fi
fi

# ⑤ 性能锚点：新原语在 66KB 串上不得退化为逐位置分配（对象数上限 5000/200 轮）
cat > "$W/perf.px" <<'PX'
import std.strings
def main():
    var unit = "0123456789abcdefghij"
    var s = ""
    var i = 0
    while i < 3300:
        s += unit
        i += 1
    var sink = 0
    i = 0
    while i < 200:
        sink += index_of(s, "NOPE!") + last_index_of(s, "NOPE!") + count_of(s, "ghij")
        i += 1
    print("perf sink=" + str(sink))
main()
PX
if ( cd "$W" && "$ROOT/tools/px" build "$W/perf.px" > "$W/p_build.log" 2>&1 ); then
  NET=$(PX_GC_ALLOC_STATS=1 "$W/build/perf" 2>&1 | grep -o 'total=[0-9]*' | head -1 | cut -d= -f2)
  if [ -n "${NET:-}" ] && [ "$NET" -le 20000 ]; then
    ok "性能锚点：200 轮三次定位/计数总对象 ${NET} ≤ 20000（旧实现约 1.2 亿）"
  else
    bad "性能锚点：总对象 ${NET:-未取到} > 20000（疑似退回逐位置切片）"
  fi
else
  bad "性能锚点构建（$(tail -2 "$W/p_build.log" 2>/dev/null)）"
fi

echo "── PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
