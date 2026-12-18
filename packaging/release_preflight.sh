#!/usr/bin/env bash
# ============================================================
# release_preflight.sh —— 发布前置「版本位」检查（M377 事故的直接产物）
# ------------------------------------------------------------
# 事故（2026-11-06）：
#   m377_chain_wrap.sh 跑完 253 门（2h05m，全绿）后直接调 make_tag.sh，
#   而源码版本串还停在 0.2.376 ⇒ 闸门（缺陷 638）拒绝：rc=3 · tag=无。
#   代价：2 小时门跑完才知道「版本位没抬」，白等一轮。
#
# 本脚本只做一件事：把「tag 段（里程碑号）== 源码版本串 patch 段」这一条
#   在**跑门之前**用 1 秒钟判掉。
#
# 判据来源（都不写死数字）：
#   里程碑  = CHANGELOG.md 第一个二级标题 "## M<num>：" 的 num
#   版本串  = tools/px 里 ^SELFHOST_VER="X.Y.Z"
#   一致    = X.Y.Z 的 Z == num
#
# 用法：release_preflight.sh [--root <仓库根>] [--quiet]
#       release_preflight.sh --gates          # 提交前门档（见下）
#       release_preflight.sh --self-test      # 正控 + 负控（含前提自证）
# 退出码：0 = 一致，可以开跑 · 3 = 版本位未抬（附修法）· 2 = 参数/环境错
#         4 = --gates 档有门判红 · 1 = 自测失败
#
# --gates 档（2026-11-11 用户令「做提交前跑」）：
#   M390 单日白跑两轮全量链（r1 92min 判 12 红 · r3 92min 判 2 红），红的**全部**是
#   登记类判据 —— 域前缀闭集、三轨对拍、登记表⇄磁盘。这些门自己跑只要 30 秒~12 分钟。
#   用 92 分钟的反馈周期去发现 30 秒能发现的问题，就是这一档要消除的东西。
#   顺序：commit（树净）→ release_preflight.sh --gates → 起全量链
# ============================================================
set -uo pipefail

ROOT=""; QUIET=0; SELF=0; GATES=0
while [ $# -gt 0 ]; do
    case "$1" in
        --root) ROOT="${2:-}"; shift 2 ;;
        --quiet) QUIET=1; shift ;;
        --self-test) SELF=1; shift ;;
        --gates) GATES=1; shift ;;
        -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数：$1" >&2; exit 2 ;;
    esac
done

check() {  # check <root> → 打印结论，rc 0/3/2
    local r="$1" ms ver p z
    [ -f "$r/CHANGELOG.md" ] || { echo "❌ 缺 CHANGELOG.md：$r" >&2; return 2; }
    [ -f "$r/tools/px" ]     || { echo "❌ 缺 tools/px：$r" >&2; return 2; }

    ms="$(grep -m1 -oE '^## M[0-9]+' "$r/CHANGELOG.md" 2>/dev/null | grep -oE '[0-9]+' || true)"
    ver="$(grep -m1 -oE '^SELFHOST_VER="[0-9]+\.[0-9]+\.[0-9]+"' "$r/tools/px" 2>/dev/null | sed 's/^SELFHOST_VER="//; s/"$//' || true)"

    # 判据必须「取得到」才算数 —— 取不到一律 rc=2，绝不静默当绿（缺陷 288 的纪律）
    [ -n "$ms" ]  || { echo "❌ CHANGELOG.md 顶部没有 '## M<数字>：' 标题行（GATE_7 要求每轮必须有）" >&2; return 2; }
    [ -n "$ver" ] || { echo "❌ tools/px 里读不到 SELFHOST_VER=\"X.Y.Z\"" >&2; return 2; }

    p="$(echo "$ver" | awk -F. '{print $3}')"
    if [ "$p" = "$ms" ]; then
        [ "$QUIET" = 1 ] || echo "VERSION-POSITION=OK 源码=$ver 里程碑=M$ms"
        return 0
    fi
    echo "VERSION-POSITION=STALE 源码=$ver 里程碑=M$ms 期望=0.2.$ms" >&2
    echo "   修法（顺序固定，别跳步）：" >&2
    echo "     ./packaging/bump_version.sh X.Y.$ms          # 改 9 处字面量" >&2
    echo "     ./selfhost/rebake_bin.sh --rebake-all        # 必须 --rebake-all，否则 pxi/pxfmt/pxlsp/pxmcp 仍印旧版本" >&2
    echo "     ./selfhost/rebake_bin.sh --check-all         # 期望 14/14" >&2
    echo "     bash selfhost/check_version_golden.sh && bash selfhost/check_version_drift.sh && ./selfhost/bootstrap_prove.sh" >&2
    echo "     git commit → packaging/make_tag.sh --milestone $ms --push" >&2
    return 3
}

# ── 提交前门档（--gates）─────────────────────────────────────
# 清单只写门名，**不写路径**：每个名字必须在 selfhost/gates.registry.sh 里以
#   `run <name> ` 存在，否则 rc=2。名字打错 = 静默跳过 = 假绿，故按环境错处理。
# runner 可注入（PREFLIGHT_RUN_GATES）：自测用它换成 stub，绝不跑真门。
PRECHECK_GATES=(
    m191_error_codes m192_encfamily m193_errcodes2   # 错误码域前缀闭集
    m196_msg_parity m197_builtin_arity               # 三轨 builtin 对拍
    m199_argtype                                     # 负控锚点有效性
    m282_registry_020 m187_registry_import           # 登记表 ⇄ 磁盘（m187 约 700s，本档最慢的一门）
    version_drift version_golden                     # 版本字面量 9 处 + 自举基准（M392 首跑 3 红里的 2 红，几秒一门）
    fmt_check                                        # pxfmt 规范（M391 首跑红之一，20s）
    m410_criteria_scan                               # M410：判据自欺扫描（判绿必须证扫描面，秒级）
    # ── M411 S1：入册六账本前置（12 → 20 门，实测代价 +~7min，换掉「100min 分片才发现」）──
    #   病史：M408 r4 / M409 r1 / M410 r1 三次的红门都是「新增一门，六处账本没同步」，
    #   而这几门本身只要 1~247s（本机实测：gate_inputs 3 · m264 6 · m283 110 ·
    #   m276 6 · gate_lock_guard 1 · gate_timeouts 34 · m400 247 · quiet_archive 0）。用 100min 的反馈周期发现 30s 能发现的问题，必须前置。
    #   覆盖：M410 r1 的 9 红里 5 类（gate_inputs / 共用 /tmp / 门级锁 / 超时 / 耗时基线）、
    #         M409 r1 的 13 红里 9 门。
    gate_inputs m264_gate_shared_tmp m283_gate_premise   # 新门读了什么（宿主档 · 共用 /tmp · 外部前提）
    m276_gate_lock gate_lock_guard                       # 新门进分片但没挂门锁 ⇒ 并发假红
    gate_timeouts m400_baseline_feedback                 # 超时声明 + 耗时基线回灌（本档最慢 247s）
    quiet_archive                                        # quiet 归档不漂移（读宿主 /data/gatevm 档，秒级）
    # ── M412 S1：把「新脚本不守仓库既有纪律」也前置（20 → 21 门，实测 +5s）──
    #   病史：M411 r1（head=3336a70）整轮 100 分钟只红了 1 门 pkg_pipe_grep ——
    #   我新写的 recheck_loadsensitive.sh 用了 `… | grep -q`（SIGPIPE）。这门全仓扫描只要 5s。
    #   用 100 分钟的反馈周期发现 5s 能发现的问题，与 M411 S1 是同一个错误。
    pkg_pipe_grep                                        # 管道形态棘轮（`| grep -q` 等 SIGPIPE 形态，实测 5s）
    # ── M414 S1：把「判据口径」本身也前置（21 → 22 门，实测 ~2s）──
    #   病史：M413 的 BLIND 判据把「发布链还在跑」当成「叫不醒」⇒ 每次发版必误报一次 p0
    #   （2026-11-17 21:37 用户被假警报叫醒）。这门守 WAITING 口径 + p0 防抖。
    m414_notify_waiting                                  # probe 权威 + 在途单元兜底 + p0 防抖（秒级）
    # ── M415 S1：把「本地绿 ≠ 远端绿」也前置（22 → 23 门，实测 ~20s）──
    #   病史：CI 连续 15 轮红、本地 289 门全绿，发布链照常判 GREEN（2026-11-18 才发现）。
    #   这门静态扫 CI 会跑的门里谁在依赖宿主面，并把两处真修钉住（含负控）。
    m415_cleanenv                                        # 宿主面可缺失 + 豁免登记带到期（实测 ~20s）
    # ── M419 S1：把「文档写的和实现相反」也前置（23 → 24 门，实测 ~3s）──
    #   病史：spec §2.4 列 35 键而实现 41 键（多列假的 type、漏列 7 个真的）、§5.8 仍写「不做
    #   try/catch」而 M392 已实现 ⇒ 照文档写 px 直接 E2001；12 份 KEYWORDS 副本零判据看管。
    #   这类「文档滞后」不会让任何编译门红，只能靠专门的判据发现，且它只要 3 秒。
    m419_keyword_sync                                    # 保留字表三方对账 + 三扰动负控（实测 ~3s）
    # ── M422 S1：把「示例编译不过」也前置（24 → 25 门，实测 ~20s）──
    #   病史：10 个顶层示例编译不过（E3002×9 / E2001×1），而它们全是 BLACKBOX ⇒ 全量门天然看不见，
    #   295 门跑完 100 分钟也照样绿。这门 20 秒就能判掉。
    m422_examples_compile                                # 顶层 120 示例逐条编译 + 豁免账 STALE（实测 ~20s）
    # ── M426 S1：把「示例跑得动吗」也前置（28 → 29 门）──
    #   病史：M422 只保证编译过。实测 120 个里 82 能跑 / 36 红 / 2 超时，而**没有任何门跑过它们**；
    #   红项里 4 个是真缺陷（三个示例仍断言 M189/M201 废止的「越界→null」；m28 断言
    #   tz_offset("+0800") 而实现返回 null ⇒ 示例对了、实现错了）。这门一次就判掉。
    #   耗时：首次冷缓存约 10 分钟（runtime 重烘后 .rtcache 全失效），热缓存后约 1–2 分钟。
    m426_examples_run                                    # 顶层示例 build+跑 + 豁免账六类（冷 ~10min / 热 ~90s）
    m423_pxexec_portable                                 # px_exec 定位/假池/响亮报错（实测 ~35s 冷 · 缓存后 ~5s）
    # ── M424 S1：把「每次 px_exec 白付 30ms」也前置（26 → 27 门，实测 ~90s 冷 · 缓存后 ~10s）──
    #   病史：M423 关掉假池后，px_exec 每请求仍在 fork+exec 1485 行 bash 包装器（41ms），
    #   而同一发行版的 bootstrap/pxi 直跑只要 9–12ms ⇒ 产品级固定开销，且没有任何门看得见。
    #   这门同时钉住「直连」与「与 px run 逐字节等价」（10 例）+ 判据有牙（强制 CLI ≥1.5×）。
    m424_pxexec_direct                                   # 直连 pxi + 等价性 + 比例负控（实测 ~90s 冷）
    # ── M425 S1：把「px build 每次白付一秒多」也前置（27 → 28 门，实测 ~21s）──
    #   病史：.rtcache 只缓存 runtime 的 .o，用户程序产物零缓存 ⇒ 3 行程序 1251–1623ms（产物逐字节相同）。
    #   这门 21 秒判掉「缓存改变了语义」的全部已知形态：串味（basename）/源码/依赖/flag 失效/
    #   坏条目不命中/失败与诊断不缓存/并发原子写；环境不成立 rc=3。
    m425_build_cache                                     # px build 产物缓存 + 串味负控（实测 ~21s 冷）
    # ── M427：opts 键名白名单（302 门里的 m427_opts_whitelist · 实测 ~95s，含一次 runtime 重建）──
    #   病史：px_serve 的 opts 拼错键**静默忽略**（服务照起、配置不生效）。
    #   这门 95 秒判掉：键表契约 / 未知键响亮 / 14 键逐个单传必须起服务 / P6 负控自证（真重建）。
    m427_opts_whitelist                                  # px_serve opts 白名单（实测 ~95s 冷）
    # ── M428：opts 值域契约（303 门里的 m428_opts_valuerange · 实测 ~120s，含一次 runtime 重建）──
    #   病史：键名 M427 已响亮，但「值不对」仍静默 —— rate_limit{window_sec:-5} ⇒ 限流**根本不启用**
    #   （安全面）；max_body_size:500 静默夹到 1024；max_conn:0 / gzip_level:99 / http3.port:70000 静默忽略。
    #   这门判：A 类响亮（键名+区间+实收值）/ B 类夹取必须留痕 / 限流必须真限流 / 边界值仍能起服务 / P6 负控自证。
    m428_opts_valuerange                                 # px_serve opts 值域（实测 ~120s 冷）
    # ── M429：px run 的信号与进程树（304 门里的 m429_pxrun_signal · 实测 ~15s）──
    #   病史：kill 掉 px 的 pid 停服务 ⇒ **pxi 照旧 LISTEN**（杀父留孙、端口永不释放）。
    #   这门 15 秒判：形状（4 信号转发 + wait 循环 + KILL 兜底 + 不许改 exec）/
    #   TERM·HUP 动态负控（真起服务 + GET 200 自证 + 端口释放）/ 退出码透传 / 提示回归 /
    #   P6 负控自证（仓外副本打掉 trap ⇒ 孤儿必复现）；本门自己不留监听。
    m429_pxrun_signal                                    # px run 信号与进程树（实测 ~15s）
    # ── M430：门跑完不许留监听（305 门里的 m430_gate_portscan · 实测 ~8s）──
    #   病史：假门「起监听就退出」⇒ 运行器判 ✅、TSV 记 OK，监听与孤儿留着（缺陷 879）。
    #   机制：marker 归属（门前缀 PUXIAN_GATE_MARK + /proc/<pid>/environ），不用快照差集
    #         （分片并发会误归因）；命中即判红 + 回收；失败门同样回收。
    #   这门 8 秒判：形状 5 条 + P2 前提自证 + P3 认出孤儿 + P4 不误伤 +
    #   N1 端到端负控（真跑 run_gates.sh）+ P1 正控 + P5 豁免账 + P6 负控自证 + G1/G2/G3。
    m430_gate_portscan                                   # 端口残留扫描机制（实测 ~8s）
    # ── M432：请求体长度声明契约（306 门里的 m432_request_framing · 实测 ~180s，含一次负控重建）──
    #   病史：CL:abc / CL:-1 / 双 CL 冲突 / CL+TE 并存 四种非法形态全部 200（静默）——
    #   同一句 atoi 的四个副本；前三条 = 与反向代理的请求边界分歧（RFC 9112 §6.2/§6.3 走私面）。
    #   附带缺陷 892：拒绝后直接 close，未读体触发 RST ⇒ 客户端可能收不到这条 400。
    #   这门判：16 条状态判据 + P14「响应真读得到」+ N1 负控自证（摘掉 feed+resolve 必失效）+ G1/G2/G3。
    m432_request_framing                                 # 请求体长度声明契约（实测 ~180s）
    # ── M433：发布自锁口径（307 门里的 m433_publish_scope · 实测 ~6s）──
    #   病史：链全绿却因主树 WIP 被 ABORT（缺陷 896）；门跑在 worktree@被测 commit，
    #   主树未提交改动进不了测试面 ⇒ 老口径错杀。只拦 tools/px（版本闸读工作树）。
    m433_publish_scope                                   # 被测面⇄发布面口径（实测 ~6s）
    # ── M434：头部字段语法契约（308 门里的 m434_header_syntax · 实测 ~240s，含一次负控重建）──
    #   病史（2026-11-22 19:5x）：字段行只找第一个冒号，名字/值/重复都不校验 ⇒ 失败方式全是静默。
    #   `Content-Length : 5`（冒号前空格）⇒ 名带空格认不出 ⇒ 体静默丢弃；体分片到达时那批字节
    #   被当成**下一条请求执行**（同一连接两个 200）= 与前置代理的消息边界分歧 = 请求走私入口。
    #   `GARBAGE` / `: v` / obs-fold ⇒ 整行静默丢弃；`Host: a`+`Host: b` ⇒ last-win 静默覆盖。
    #   这门判：H0 正控 + 10 条非法头 ⇒ 400 + 6 条合法头 ⇒ 200（防过度修复）+ H17 端到端 desync
    #   + H18 响应可读（缺陷 892 RST 坑）+ N1 负控（**含负控服务存活前提自证**，缺陷 898）+ G1/G2/G3。
    m434_header_syntax                                   # 头部字段语法契约（实测 ~240s）
    # ── M435：响应头行级防护（309 门里的 m435_resp_header_guard · 实测 ~300s，含一次负控重建）──
    #   病史（2026-11-22 22:0x）：px_serve 有 px_hdr_append 防护，但 px_http_build_response
    #   自己手揂 "K: V\r\n" ⇒ 响应头注入（CRLF 响应拆分）+ 重复 CL + TE+CL 并存 + 状态码越界。
    m435_resp_header_guard                               # 响应头行级防护（实测 ~300s）
    # ── M438 S1：把「指向源码自身的门」也前置（37 → 43 门，实测 +82s：m421 57 · paths 22 · 余 3）──
    #   病史（同族第 5 次，全都是「改了源码/语料/门，却没跑指向它们自身的门」）：
    #     M435 5 红 · M437 r2 9 红 · M437 r3 1 红（m421 语料没登记）·
    #     M437 r4 2 红（新 verify.sh 漏 source gate_lock.sh）·
    #     M438 r1 1 红（runtime.c 注释写「M438（缺陷 913）」，而 913 属 M437，M438 声明集合是 [915,916]）。
    #   这几门本身都只要 1~21s，却一直靠 2 小时的全量链才发现 —— 与 M411/M412/M414/M415/M422/M426
    #   完全同一个错误。全树扫描面：门注册双向账 / 缺陷号引用 / 索引残留 / 门内绝对路径 /
    #   孤儿门 / 示例语料登记。
    check_defect_refs                                    # 里程碑↔缺陷编号必须落在声明集合内（M241 · 实测 1s）
    gate_registry                                        # 本地清单 ⇄ ci.yml 双向一致（M243 · 实测 1s）
    eco_index                                            # 索引重生成物不许留在工作树（实测 2s）
    check_gate_paths                                     # 门里不许写死开发机绝对路径（M213 · 实测 21s）
    orphan_gates                                         # 有 verify.sh 就必须有运行器跑它（M249/M401）
    m421_examples_coverage                               # 示例语料必须登记 + 不许只有黑盒（M421）
    # ── M524 · D1070：自举证明也前置（43 → 44 门，基线实测 35s · chain-20261218-214925）──
    #   病史：preflight 43 门里没有 bootstrap_prove —— 只有第 66 行「版本位修法」的提示文案
    #   提到它。编译器源码（selfhost/*.px）改坏「自举一致性」（pxc 编 compiler.px 与
    #   golden/compiler.c 逐字节不一致）时，要等 3 小时全量链才被发现。
    #   门号写法：registry 里是 run bootstrap_prove bash selfhost/bootstrap_prove.sh ⇒ 名字
    #   bootstrap_prove；它不进 404 门分片之外的新号，直接复用既有门（基线 35s 已有一行）。
    bootstrap_prove
)

ms_is_numeric() {  # 里程碑号必须纯数字：0 是，1 否
    # M451 · 缺陷 975（我自己的）：通行证判据第一版写成 [ -z "${_ms//[!0-9]/}" ]。
    #   「删掉非数字字符」对纯数字串返回**原串**（"451" → "451"）⇒ 判据恒假 ⇒
    #   戳永远写不出来，而函数仍 return 0：前置报 OK、起链被自家闸拒 ⇒ 发布静默堵死。
    #   显式 case 判非数字（与 make_tag.sh / shard_run.sh 同一写法，别再用负类替换做「纯数字」判断）。
    case "${1:-}" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac
}

gate_check() {  # gate_check <root> → 0 全绿 / 4 有红 / 2 环境错
    local r="$1" reg="$1/selfhost/gates.registry.sh" g rc log tsv rows t0 missing=0

    # D1085：负控哨兵在 ⇒ 上次就地改源码的负控门没还原 ⇒ 拒起（防 tag/发布踩在打桩树上）
    local _gd_s; _gd_s="$(git -C "$r" rev-parse --absolute-git-dir 2>/dev/null)"
    if [ -n "$_gd_s" ] && [ -d "$_gd_s/negctl-inflight" ] && [ -n "$(ls -A "$_gd_s/negctl-inflight" 2>/dev/null)" ]; then
        echo "❌ 负控哨兵在（$_gd_s/negctl-inflight 非空）—— 上次负控未还原，拒绝跑 preflight 门档" >&2
        return 2
    fi

    [ -f "$reg" ] || { echo "❌ 缺 registry：$reg" >&2; return 2; }

    # ① 存在性自证：名字不在 registry ⇒ 环境错，绝不「跳过继续」
    for g in "${PRECHECK_GATES[@]}"; do
        grep -qE "^run ${g} " "$reg" || { echo "❌ 门名不在 registry：$g（打错即静默跳过 ⇒ 按环境错）" >&2; missing=1; }
    done
    [ "$missing" = 0 ] || return 2

    # ② 树脏只警告不拒（2026-12-15 用户令撤销树净闸：门在 worktree@HEAD 里跑，主树 WIP 进不了测试面）；
    #   但**跑门期间**被测物不能变 ⇒ 先记下跑前 status（_st0），跑完必须与它一致（见 ④）。
    local _st0
    _st0="$(git -C "$r" status --porcelain 2>/dev/null)"
    if [ -n "$_st0" ]; then
        echo "⚠️ 工作树有未提交改动（$(printf '%s\n' "$_st0" | grep -c .) 项）—— 照常跑；门跑期间不得再变" >&2
    fi

    local runner="${PREFLIGHT_RUN_GATES:-$r/selfhost/run_gates.sh}"
    { [ -x "$runner" ] || [ -f "$runner" ]; } || { echo "❌ 找不到门运行器：$runner" >&2; return 2; }

    t0=$SECONDS
    log="$(mktemp)"
    tsv="$log.tsv"
    # 落盘目标（M400）：目录不可写 ⇒ 空 ⇒ 行为退回旧样（只记日志，不让它挡住发布）
    local tsdir tep=""
    tsdir="${PX_PREFLIGHT_TSVDIR:-/data/gatevm}"
    if mkdir -p "$tsdir" 2>/dev/null && [ -w "$tsdir" ]; then
        tep="$tsdir/preflight-$(date +%Y%m%d-%H%M%S).times.tsv"
    fi
    # 不用管道接 runner：rc 必须是门自己的 rc（缺陷 696 的形状：管道吞掉对侧状态）
    # GATE_TSV 指到临时文件：下面要用「台账行数」证明**这几门真的跑了**，
    #   因为实测 run_gates.sh 对不存在的门名会 rc=0 + 「跳过 267 门」⇒ rc=0 不足以证明跑过。
    #
    # ── M444 · 缺陷 933：门档输出**边跑边转**，不再攒到结束才 tail -30 ──────────
    #   病史：2026-11-24 跑 M443 收口时本档耗时 42 分钟（1867s），而这 42 分钟里
    #     调用方看到的日志**全程 0 字节** —— 既看不出跑到哪一门，也判断不了是慢还是卡死，
    #     只能去翻 /tmp/gate_*.log 拼。根因就是下面这行重定向：runner 的输出进了临时 $log，
    #     本档只在结束时 tail -30 一次。
    #   做法：后台 tail -f 把**新增行**实时转给 stderr（run_gates.sh 每门完成即打印 ✅/❌）。
    #     不接管道 ⇒ rc 仍是门自己的 rc（缺陷 696 的形状不重犯）；
    #     tail 只读不写 ⇒ 不改变 $log 的内容与判据。
    #   关掉：PREFLIGHT_STREAM_OFF=1（自测的负控就靠它证明这条判据有牙）。
    #   ⚠️ 首版踩过的坑（留档，别再踩）：自测里写 `sp="$(strm_start …)"` 拿 PID ——
    #     命令替换会**等后台子壳退出**（它继承了替换管道），拿到的 PID 早已是死的 ⇒
    #     正控与负控前提全假红。我一度把它误判成「tail 全缓冲」，加了 stdbuf -oL；
    #     实测去掉 stdbuf 同样绿 ⇒ 缓冲是假因，PID 才是真因（HONESTY：推的要说成推的）。
    #   ⚠️ 第二版踩的坑（缺陷 1006，2026-11-30）：只做 kill+wait 只覆盖**正常退出**路径。
    #     父壳被 SIGKILL / 超时杀掉时（timeout、CI 取消、编排脚本被杀），tail -f 变成 ppid=1
    #     的孤儿、永久占着它所在 scope 的 cgroup。实测躺了 12 小时的 5 个 `tail -f /tmp/tmp.*`
    #     （M454 收口时发现）。修法：`--pid=$$` —— GNU tail 每秒查一次父进程，父没了就自退
    #     （不依赖 trap，SIGKILL 也拦得住）。
    local _tp=""
    if [ "${PREFLIGHT_STREAM_OFF:-0}" != "1" ]; then
        tail -n +1 --pid=$$ -f "$log" 1>&2 &
        _tp=$!
    fi
    GATE_TSV="$tsv" bash "$runner" --only "$(IFS=,; echo "${PRECHECK_GATES[*]}")" >"$log" 2>&1
    rc=$?
    if [ -n "$_tp" ]; then
        kill "$_tp" 2>/dev/null
        wait "$_tp" 2>/dev/null
    fi
    # ── M400 · 缺陷 763：这张表**不许再删** ───────────────────────────
    #   病史：本档的 11 门用的是同一套 900s 配额，而历史上最高的占用就在这张表里
    #   （m187 提交前门 747~755s / 900s = 83~84%，同时它在分片里只有 675~704s）。
    #   过去跑完就 `rm -f "$tsv"` ⇒ 判据的输入被删掉 ⇒ 基线永远是 10 月的手抄值。
    #   现在落盘到 $PX_PREFLIGHT_TSVDIR（默认 /data/gatevm），由 refresh_gate_baseline.sh 回灌。
    [ -n "$tep" ] && cp -f "$tsv" "$tep" 2>/dev/null && echo "计时表已落盘：$tep"
    # 流式已把每门结果实时转出；这里再回放末 30 行，只为「结论附近几门」一定被看到
    # （tail -f 被杀时最后一块可能没转出去 —— 宁可重复，不许漏）。
    echo "── 末 30 行回放（流式已在上面实时输出；本条仅为防漏）──"
    tail -30 "$log"
    # ── ①.5 M524 · D1071：入册即回灌（新门入册 ↔ 基线回灌 死锁）─────────────
    #   病史：新门写进 gates.registry.sh，而 gate_time_baseline.tsv 没有它那一行 ⇒
    #   check_gate_timeouts 的 P6 判红 ⇒ preflight 不绿 ⇒ 全量链不绿 ⇒ 回灌只在判绿后跑
    #   ⇒ 那一行永远不出现（M523 的 10 行就是人工填的）。
    #   动作：本趟非绿 且 缺基线行 ⇒ 调 preflight_backfill_baseline.sh（用本趟 tsv 的 OK 实测，
    #   没有的当场跑一次）⇒ 写基线 ⇒ 复跑 gate_timeouts（脏树允许：是我们自己刚写的基线）。
    local bf_done=0
    if [ "$rc" != 0 ] && [ -f "$r/selfhost/preflight_backfill_baseline.sh" ]; then
        local bf_out bf_rc tsv2 log2
        bf_out="$(bash "$r/selfhost/preflight_backfill_baseline.sh" --repo "$r" --tsv "$tsv" \
                  --label "preflight-$(date +%Y%m%d-%H%M%S)" 2>&1)"; bf_rc=$?
        if [ "$bf_rc" = 0 ] && grep -q '^BACKFILL added=' <<< "$bf_out"; then
            echo "🔄 入册即回灌（D1071）：$bf_out" >&2
            tsv2="$tsv.re"; log2="$log.re"
            GATE_TSV="$tsv2" bash "$runner" --only gate_timeouts --allow-dirty >"$log2" 2>&1
            rc=$?
            { grep -v $'^gate_timeouts\t' "$tsv" 2>/dev/null; cat "$tsv2" 2>/dev/null; } > "$tsv.mg" && mv "$tsv.mg" "$tsv"
            tail -5 "$log2" >> "$log"
            rm -f "$tsv2" "$log2"
            bf_done=1
        else
            echo "ℹ️ 入册即回灌：无可用实测可补（$bf_out）" >&2
        fi
    fi
    echo "PREFLIGHT-GATES $( [ "$rc" = 0 ] && echo OK || echo FAIL ) rc=$rc 门数=${#PRECHECK_GATES[@]} 耗时=$((SECONDS-t0))s"
    if [ "$rc" != 0 ]; then
        echo "   红门明细：" >&2
        grep -E '❌|^FAIL|✗' "$log" | head -20 >&2
        rm -f "$log" "$tsv"
        return 4
    fi
    rows="$(wc -l < "$tsv" 2>/dev/null || echo 0)"
    rows="${rows//[!0-9]/}"
    if [ "${rows:-0}" -lt "${#PRECHECK_GATES[@]}" ]; then
        echo "❌ 台账只有 ${rows:-0} 行 / 清单 ${#PRECHECK_GATES[@]} 门 ⇒ 这几门没真跑起来（rc=0 不算绿）" >&2
        rm -f "$log" "$tsv"
        return 2
    fi
    # ④ 结束前**再判一次**（M391 实测补上）：
    #   2026-11-11 15:29 首跑时我在门跑的过程中改了 selfhost/*.px ⇒ 「绿」对应的是**半路被换掉的代码**。
    #   2026-12-15 起起始树可以脏（见 ②）；判据改成「与跑前快照 _st0 一致」：
    #   变了 ⇒ 测量期间被测物变了 ⇒ rc=2 无效测量；一致 ⇒ 有效（哪怕本来就脏）。
    local _st1
    _st1="$(git -C "$r" status --porcelain 2>/dev/null)"
    # M524 · D1071：入册即回灌写的基线是我们自己声明的改动 ⇒ 快照基准前移到回灌之后
    if [ "$bf_done" = 1 ]; then _st0="$_st1"; fi
    if [ "$_st1" != "$_st0" ]; then
        echo "❌ 门跑期间工作树被改动 ⇒ 本次结果**无效**（不是红、也不是绿）：" >&2
        printf '%s\n' "$_st1" | head -10 | sed 's/^/     /' >&2
        rm -f "$log" "$tsv"
        return 2
    fi
    rm -f "$log" "$tsv"
    # ── M451 · 缺陷 974：给「跑过前置」盖章 —— 起链的唯一通行证 ──────────────
    #   病史（同一形状第 6 次，前 5 次见上面 M438 那段注释）：M451 16:13 提交 7cd832bf
    #   （新增一门 m451_img5_smoke），16:21 直接起链、**跳过了本档**（最后一次前置记录停在
    #   11:56 的旧 HEAD）。于是 2 小时的 332 门链在 shard 阶段红了 5 门 ——
    #   m400_baseline_feedback / gate_timeouts / m276_gate_lock / gate_lock_guard /
    #   pkg_pipe_grep，而它们**本来就在本档清单里**，6 分钟就能抓全。
    #   ⇒ 不再靠「我记得跑」：全绿后写 $STAMP_DIR/M<ms>-PREFLIGHT-PASS（含 head=），
    #     packaging/chain/launch_release_chain.sh 起链前校验该戳必须对得上本 HEAD，
    #     对不上直接拒绝起链（rc=2）。人工豁免只有 SR_SKIP_PREFLIGHT=1（响亮提示）。
    #   戳目录：默认 /data/autodrive；自测/CI 用 PX_PREFLIGHT_STAMP_DIR 隔离
    #     （自测里它跟随 PX_PREFLIGHT_TSVDIR，绝不污染真 /data/autodrive）。
    local _ver _ms _sdir _head7
    _ver="$(sed -n 's/^SELFHOST_VER="\([^"]*\)".*/\1/p' "$r/tools/px" 2>/dev/null | head -1)"
    _ms="${_ver##*.}"
    _head7="$(git -C "$r" rev-parse --short=7 HEAD 2>/dev/null)"
    if [ -n "${PX_PREFLIGHT_STAMP_DIR:-}" ]; then
        _sdir="$PX_PREFLIGHT_STAMP_DIR"
    elif [ -n "${PX_PREFLIGHT_TSVDIR:-}" ]; then
        _sdir="$PX_PREFLIGHT_TSVDIR/stamps"
    else
        _sdir="/data/autodrive"
    fi
    #   缺陷 975 修复：纯数字判定改用 ms_is_numeric（旧的 ${_ms//[!0-9]/} 恒假 ⇒ 戳从不产出）
    if [ -n "$_head7" ] && ms_is_numeric "$_ms" \
       && mkdir -p "$_sdir" 2>/dev/null && [ -w "$_sdir" ]; then
        printf 'head=%s ms=%s gates=%s ver=%s ts=%s\n' \
            "$_head7" "$_ms" "${#PRECHECK_GATES[@]}" "$_ver" "$(date +%F' '%T)" \
            > "$_sdir/M${_ms}-PREFLIGHT-PASS"
        echo "前置通行证：$_sdir/M${_ms}-PREFLIGHT-PASS（head=$_head7）"
    else
        # 拿不到版本位/HEAD（或用例夹具）⇒ 不盖章，但**不判红**：本档的职责是门，盖章是附赠
        echo "ℹ️ 未盖前置通行证（ver=${_ver:-?} head=${_head7:-?} dir=$_sdir）—— 起链会被要求重跑本档"
    fi
    return 0
}

if [ "$SELF" = 1 ]; then
    T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
    # 自测的计时表必须落在夹具目录：否则 stub 产出的 g1..g8 会污染真 /data/gatevm，
    # 再被 refresh_gate_baseline.sh 当成真门回灌进基线（M400 首次自测就会踩）。
    export PX_PREFLIGHT_TSVDIR="$T/tsv"
    mk() {  # mk <dir> <milestone> <version>
        mkdir -p "$1/tools"
        printf '## M%s：夹具\n\n正文\n' "$2" > "$1/CHANGELOG.md"
        printf '#!/usr/bin/env bash\nSELFHOST_VER="%s"\n' "$3" > "$1/tools/px"
    }
    FAIL=0; n=0
    ok()  { n=$((n+1)); echo "  ✅ $*"; }
    bad() { n=$((n+1)); FAIL=$((FAIL+1)); echo "  ❌ $*"; }

    mk "$T/p1" 377 0.2.377
    if check "$T/p1" >/dev/null 2>&1; then ok "P1 正控：M377 + 0.2.377 ⇒ 绿"; else bad "P1 正控判红（应绿）"; fi

    mk "$T/n1" 378 0.2.377
    out="$(check "$T/n1" 2>&1)"; rc=$?
    [ "$rc" = 3 ] && ok "N1 负控：里程碑抬到 M378 而版本串仍是 0.2.377 ⇒ rc=3（正是 M377 事故现场）" \
                  || bad "N1 负控 rc=$rc（应 3）"
    # 前提自证：证明扰动真的发生了（挂载点里 milestone 确实是 378）
    grep -q '^## M378' "$T/n1/CHANGELOG.md" && ok "N1 前提自证：夹具 CHANGELOG 顶部确为 M378" \
                                           || bad "N1 前提自证失败（扰动没发生，判据无效）"
    grep -q '期望=0.2.378' <<< "$out" && ok "N1 报出正确的期望版本 0.2.378" || bad "N1 没报出期望版本"

    mk "$T/n2" 379 0.2.379; sed -i 's/^## M379/## 没有里程碑行/' "$T/n2/CHANGELOG.md"
    rc=0; check "$T/n2" >/dev/null 2>&1 || rc=$?
    [ "$rc" = 2 ] && ok "N2 负控：CHANGELOG 无标题行 ⇒ rc=2（取不到就红，不当绿）" \
                  || bad "N2 负控 rc=$rc（应 2）"

    # ── --gates 档：1 正控 + 4 负控 + 3 前提自证（stub runner，绝不跑真门）──
    gmkrepo() {  # gmkrepo <dir> [skip_gate] [dirty]
        mkdir -p "$1/selfhost" "$1/tools"
        # 戳判据要读 tools/px 的 SELFHOST_VER（缺陷 975 回归：夹具缺这行 ⇒ 正控测不到盖章）
        printf '#!/usr/bin/env bash\nSELFHOST_VER="0.2.451"\n' > "$1/tools/px"
        { for g in "${PRECHECK_GATES[@]}"; do [ "$g" = "${2:-}" ] || echo "run $g bash x"; done; } \
            > "$1/selfhost/gates.registry.sh"
        cat > "$1/selfhost/run_gates.sh" <<'STUB'
#!/usr/bin/env bash
echo "stub-called $*" >> "$STUB_MARKER"
for i in $(seq 1 "${STUB_ROWS:-8}"); do printf 'g%s\tPASS\t1\t0\n' "$i" >> "${GATE_TSV:-/dev/null}"; done
exit "${STUB_RC:-0}"
STUB
        chmod +x "$1/selfhost/run_gates.sh"
        ( cd "$1" && git init -q 2>/dev/null && git add -A 2>/dev/null \
              && git -c user.email=a@b -c user.name=t commit -qm x 2>/dev/null )
        [ "${3:-0}" = 1 ] && echo junk > "$1/junk.txt"
        return 0
    }
    ga() {  # ga <dir> <stub_rc> <stub_rows> <outfile> → 打印 gate_check 的 rc
        STUB_MARKER="$1.stub.used" STUB_RC="$2" STUB_ROWS="$3" \
        PREFLIGHT_RUN_GATES="$1/selfhost/run_gates.sh" \
        gate_check "$1" >"$4" 2>&1; echo $?
    }

    gmkrepo "$T/g1"
    NG="${#PRECHECK_GATES[@]}"
    rc="$(ga "$T/g1" 0 "$NG" "$T/g1.out")"
    [ "$rc" = 0 ] && ok "G-P1 正控：$NG 门全绿 + 台账 $NG 行 ⇒ rc=0" || bad "G-P1 rc=$rc（应 0）"
    grep -q 'PREFLIGHT-GATES OK' "$T/g1.out" && ok "G-P1 汇总行 = OK" || bad "G-P1 缺 OK 汇总行"
    grep -q 'stub-called' "$T/g1.stub.used" 2>/dev/null && ok "G-P1 前提自证：stub runner 真被调用" \
                                        || bad "G-P1 前提缺失：stub 没被调用（判据不成立）"

    # M400：计时表必须**落盘**（过去跑完就 rm，最高占用只存在于被删的临时表里）
    # M411 顺手修：这行原来写 `local pf_t`，而自测块不在函数里 ⇒ bash 报
    #   "local: can only be used in a function"（不影响结果，但把 stderr 弄脏，
    #   而自测本身要判「输出干净」时会误伤）。改成普通变量赋值。
    pf_t=""; pf_t="$(ls "$PX_PREFLIGHT_TSVDIR"/preflight-*.times.tsv 2>/dev/null | awk 'END{print}')"
    if [ -n "$pf_t" ] && [ "$(grep -c . "$pf_t")" = "$NG" ]; then
        ok "G-P2 计时表落盘：$(basename "$pf_t") 有 $NG 行"
    else
        bad "G-P2 计时表没落盘或行数不对（${pf_t:-无}）—— 基线回灌将拿不到提交前门的实测"
    fi

    # ── M451 · 缺陷 975 回归：戳必须真被「写出来」──────────────────────────────
    #   病根：判据写成 [ -z "${_ms//[!0-9]/}" ]，对纯数字串替换后仍是原串 ⇒ 恒假 ⇒
    #   戳从不落盘，而函数 return 0 ⇒ 前置报 OK、起链被自家闸拒 ⇒ 发布静默堵死。
    #   G-P3 正控钉住「写出来了」，G-N6 盯住判定函数（含旧写法的前提自证）。
    _pf="$PX_PREFLIGHT_TSVDIR/stamps/M451-PREFLIGHT-PASS"
    _g1h="$(git -C "$T/g1" rev-parse --short=7 HEAD 2>/dev/null)"
    if [ -f "$_pf" ] && grep -q "head=$_g1h" "$_pf" 2>/dev/null && grep -q 'ms=451' "$_pf" 2>/dev/null; then
        ok "G-P3 通行证真写出：M451-PREFLIGHT-PASS 含 head=$_g1h ms=451"
    else
        bad "G-P3 通行证没写出/内容不符（$_pf）—— 起链会被自己的闸拒（缺陷 975 现场）"
    fi
    if ms_is_numeric 451 && ! ms_is_numeric '45x' && ! ms_is_numeric ''; then
        ok "G-N6 负控：ms_is_numeric 451→真 / 45x→假 / 空→假"
    else
        bad "G-N6 ms_is_numeric 判定错（非数字必须回非零）"
    fi
    _t="451"; _olds="${_t//[!0-9]/}"
    [ "$_olds" = 451 ] && ok "G-N6 前提自证：旧写法对『451』替换后仍是『451』⇒ 判据恒假（缺陷 975 成因）" \
                        || bad "G-N6 前提缺失：旧写法没复现出恒假，负控不成立"

    gmkrepo "$T/g2"
    rc="$(ga "$T/g2" 1 "$NG" "$T/g2.out")"
    [ "$rc" = 4 ] && ok "G-N1 负控：有一门判红 ⇒ rc=4" || bad "G-N1 rc=$rc（应 4）"

    gmkrepo "$T/g3" m187_registry_import
    rc="$(ga "$T/g3" 0 "$NG" "$T/g3.out")"
    [ "$rc" = 2 ] && ok "G-N2 负控：门名不在 registry ⇒ rc=2（不许静默跳过当绿）" || bad "G-N2 rc=$rc（应 2）"
    grep -q '门名不在 registry：m187_registry_import' "$T/g3.out" && ok "G-N2 点名了缺失的那门" || bad "G-N2 没点名"

    gmkrepo "$T/g4" "" 1
    [ -n "$(git -C "$T/g4" status --porcelain 2>/dev/null)" ] && ok "G-N3 前提自证：假 repo 确实是脏的" \
                                                              || bad "G-N3 前提缺失：假 repo 不脏"
    rc="$(ga "$T/g4" 0 "$NG" "$T/g4.out")"
    [ "$rc" = 0 ] && ok "G-N3 新口径（2026-12-15 撤销树净闸）：树脏且跑门期间未变 ⇒ rc=0" \
                  || bad "G-N3 rc=$rc（应 0）"

    # G-N3b 负控（同一条快照判据的牙）：起始就脏 + 门跑期间又变 ⇒ 必须 rc=2
    gmkrepo "$T/g4b"
    cat > "$T/g4b/selfhost/run_gates.sh" <<'STUB2'
#!/usr/bin/env bash
echo "late-edit" > "$STUB_REPO/late.txt"
for i in $(seq 1 "${STUB_ROWS:-8}"); do printf 'g%s\tPASS\t1\t0\n' "$i" >> "${GATE_TSV:-/dev/null}"; done
exit 0
STUB2
    chmod +x "$T/g4b/selfhost/run_gates.sh"
    ( cd "$T/g4b" && git add -A 2>/dev/null && git -c user.email=a@b -c user.name=t commit -qm runner2 2>/dev/null )
    echo "pre-dirty" > "$T/g4b/junk.txt"
    rc="$(STUB_REPO="$T/g4b" STUB_ROWS="$NG" PREFLIGHT_RUN_GATES="$T/g4b/selfhost/run_gates.sh" \
          gate_check "$T/g4b" >"$T/g4b.out" 2>&1; echo $?)"
    [ "$rc" = 2 ] && ok "G-N3b 负控：起始脏 + 跑期间又变 ⇒ rc=2（快照比对有牙）" || bad "G-N3b rc=$rc（应 2）"

    # 实测 run_gates.sh 对不存在的门名回 rc=0 + 「跳过 267 门」⇒ rc=0 不足以证明跑过。
    # 这一条负控就是钉住那个前提：stub 回 0 但台账 0 行，必须判环境错而不是绿。
    gmkrepo "$T/g5"
    rc="$(ga "$T/g5" 0 0 "$T/g5.out")"
    [ "$rc" = 2 ] && ok "G-N4 负控：rc=0 但台账 0 行（这几门没真跑）⇒ rc=2" || bad "G-N4 rc=$rc（应 2）"

    # G-N5（M391 实测补）：**门跑期间**树被改动 ⇒ 本次结果无效 ⇒ rc=2。
    #   现场：2026-11-11 15:29 首跑时我在跑的过程中改 selfhost/*.px（开发三元表达式），
    #   开始时的树净自证已过 ⇒ 「绿」对应的是半路被换掉的代码。
    #   stub：开跑前树净，跑的时候自己新建一个文件（模拟「测量期间被测物变了」）。
    gmkrepo "$T/g6"
    cat > "$T/g6/selfhost/run_gates.sh" <<'STUB2'
#!/usr/bin/env bash
echo "late-edit" > "$STUB_REPO/late.txt"      # 跑的过程中改动工作树
for i in $(seq 1 "${STUB_ROWS:-8}"); do printf 'g%s\tPASS\t1\t0\n' "$i" >> "${GATE_TSV:-/dev/null}"; done
exit 0
STUB2
    chmod +x "$T/g6/selfhost/run_gates.sh"
    ( cd "$T/g6" && git add -A 2>/dev/null && git -c user.email=a@b -c user.name=t commit -qm runner 2>/dev/null )
    rc="$(STUB_REPO="$T/g6" STUB_ROWS="$NG" PREFLIGHT_RUN_GATES="$T/g6/selfhost/run_gates.sh" \
          gate_check "$T/g6" >"$T/g6.out" 2>&1; echo $?)"
    [ "$rc" = 2 ] && ok "G-N5 负控：门跑期间树被改动 ⇒ rc=2（无效测量，不当绿）" || bad "G-N5 rc=$rc（应 2）"
    grep -q '门跑期间工作树被改动' "$T/g6.out" && ok "G-N5 报出了「无效测量」而不是含糊失败" || bad "G-N5 文案不对"
    [ -f "$T/g6/late.txt" ] && ok "G-N5 前提自证：扰动（跑期间的改动）确实发生了" || bad "G-N5 前提缺失"

    # ── M444（缺陷 933）：门档输出必须**边跑边转**（不是结束时一次吐出）──
    #   病史：M443 收口跑本档 42 分钟，调用方日志全程 0 字节 ⇒ 看不出在跑哪一门。
    #   判据（带牙）：stub 先打一行 EARLY、睡 3s、再打 LATE。
    #     正控：EARLY 必须在 stub **仍在跑**时就已经出现在输出里；
    #     负控：PREFLIGHT_STREAM_OFF=1 时，同样的 1 秒时刻输出里**不能**有 EARLY
    #           （且那一刻进程还活着 —— 前提自证：证明我们量的确实是「中途」而不是「跑完了」）。
    gmkrepo "$T/g7"
    cat > "$T/g7/selfhost/run_gates.sh" <<'STUB3'
#!/usr/bin/env bash
echo "STREAM-MARK-EARLY"
sleep 3
for i in $(seq 1 "${STUB_ROWS:-8}"); do printf 'g%s\tPASS\t1\t0\n' "$i" >> "${GATE_TSV:-/dev/null}"; done
echo "STREAM-MARK-LATE"
exit 0
STUB3
    chmod +x "$T/g7/selfhost/run_gates.sh"
    ( cd "$T/g7" && git add -A 2>/dev/null && git -c user.email=a@b -c user.name=t commit -qm stream 2>/dev/null )
    # ⚠️ 不能用 `sp="$(strm_start …)"`：命令替换会**等**后台子壳退出（它继承了替换管道）
    #   ⇒ 拿到的 PID 早已是死的，正控与负控前提都会假红（首版就踩了这个）。
    #   所以 strm_start 直接写在当前 shell，PID 用全局变量带回。
    strm_pid=""
    strm_start() {  # strm_start <outfile> [VAR=VAL...] → 起后台 gate_check，PID 存 strm_pid
        local outf="$1"; shift
        : > "$outf"
        ( export STUB_ROWS="$NG" PREFLIGHT_RUN_GATES="$T/g7/selfhost/run_gates.sh"
          [ $# -gt 0 ] && export "$@"
          gate_check "$T/g7" >"$outf" 2>&1 ) &
        strm_pid=$!
    }
    strm_start "$T/g7.out"
    sp="$strm_pid"
    early_seen=0
    for _i in $(seq 1 60); do
        if grep -q 'STREAM-MARK-EARLY' "$T/g7.out" 2>/dev/null; then
            kill -0 "$sp" 2>/dev/null && early_seen=1
            break
        fi
        sleep 0.1
    done
    wait "$sp" 2>/dev/null
    [ "$early_seen" = 1 ] && ok "G-P3 流式正控：EARLY 行在 runner 仍在跑时就已输出" \
                          || bad "G-P3 非流式：EARLY 行直到结束才出现（缺陷 933 复现）"
    grep -q 'STREAM-MARK-LATE' "$T/g7.out" && ok "G-P3 前提自证：流没断（LATE 也到达）" \
                                           || bad "G-P3 前提缺失：LATE 没到达"

    strm_start "$T/g7off.out" PREFLIGHT_STREAM_OFF=1
    sp="$strm_pid"
    sleep 1
    off_mid=0
    kill -0 "$sp" 2>/dev/null || off_mid=1     # 1=已退出（前提不成立）
    off_early=0
    grep -q 'STREAM-MARK-EARLY' "$T/g7off.out" 2>/dev/null && off_early=1
    wait "$sp" 2>/dev/null
    [ "$off_mid" = 0 ] && ok "G-P3 负控前提自证：关闭流式时第 1 秒 runner 仍在跑（量的确实是中途）" \
                       || bad "G-P3 负控前提不成立：第 1 秒 runner 已退出，判据无效"
    [ "$off_early" = 0 ] && ok "G-P3 负控：PREFLIGHT_STREAM_OFF=1 时中途输出里没有 EARLY（判据有牙）" \
                         || bad "G-P3 负控红不了：关掉流式后中途仍能收到 EARLY"

    # ── M524 · D1070：bootstrap_prove 必须在 PRECHECK_GATES 里 + 负控（registry 缺它 ⇒ rc=2）──
    #   病史：43 门清单里没有它（只有第 66 行的修法提示文案提到）⇒ 自举一致性坏了要等
    #   3 小时全量链才发现。本断言钉住「前置清单里看得见」，负控钉住「它真被存在性检查看管」。
    _has_bp=0
    for _g in "${PRECHECK_GATES[@]}"; do [ "$_g" = "bootstrap_prove" ] && _has_bp=1; done
    [ "$_has_bp" = 1 ] && ok "G-P4 D1070：PRECHECK_GATES 含 bootstrap_prove（$NG 门）" \
                       || bad "G-P4 PRECHECK_GATES 不含 bootstrap_prove（D1070 未修）"
    gmkrepo "$T/g8" bootstrap_prove
    rc="$(ga "$T/g8" 0 "$NG" "$T/g8.out")"
    [ "$rc" = 2 ] && ok "G-N7 负控：registry 里删掉 bootstrap_prove ⇒ rc=2（清单项不是摆设）" \
                  || bad "G-N7 rc=$rc（应 2）"
    grep -q '门名不在 registry：bootstrap_prove' "$T/g8.out" 2>/dev/null \
        && ok "G-N7 点名缺的那门 = bootstrap_prove" || bad "G-N7 没点名 bootstrap_prove"

    # ── M524 · D1071：入册即回灌（静态锚点 + 负控 + helper 自测）──
    judge_backfill_anchor() {
        local f="$1"
        grep -qF 'preflight_backfill_baseline.sh"' "$f" || return 1
        grep -qF '^BACKFILL added=' "$f" || return 1
        grep -qF -- '--only gate_timeouts --allow-dirty' "$f" || return 1
        return 0
    }
    if judge_backfill_anchor "$0"; then
        ok "G-P5 D1071：preflight 有入册即回灌分支（缺行 ⇒ backfill ⇒ 复跑 gate_timeouts）"
    else
        bad "G-P5 D1071：preflight 缺入册即回灌分支"
    fi
    NEGBF="$T/pf_neg_backfill.sh"
    grep -vF 'preflight_backfill_baseline.sh' "$0" > "$NEGBF"
    if judge_backfill_anchor "$NEGBF"; then
        bad "G-N8 负控不成立：删掉回灌调用后锚点判据仍绿（没牙）"
    else
        ok "G-N8 负控成立：删掉回灌调用 ⇒ 锚点立刻红"
    fi
    _bfh="$(dirname "$0")/../selfhost/preflight_backfill_baseline.sh"
    _bfst=""
    [ -f "$_bfh" ] && _bfst="$(bash "$_bfh" --self-test 2>&1)"
    if [ -f "$_bfh" ] && grep -q 'PREFILL-BACKFILL-SELFTEST pass=[0-9]* fail=0' <<< "$_bfst"; then
        ok "G-P6 D1071：helper 自测全过（11 例：正控 · 当场跑 · 补不全 rc=1 · 无缺门 · dry-run · 环境）"
    else
        bad "G-P6 D1071：helper 自测未过或文件不存在（$_bfh）"
    fi

    echo "── 自测：$((n-FAIL))/$n 通过 ──"
    [ "$FAIL" = 0 ] || exit 1
    exit 0
fi

if [ -z "$ROOT" ]; then
    # 缺陷 300：门里不许出现**开发机绝对路径**（本机绿 / CI 红；分片档还会污染被测树）。
    #   原兜底写死了 /data/code/puxian —— 本脚本入仓后被 check_gate_paths 当场抓到（M393 首跑红）。
    #   改成按脚本位置推导；仓库根 = 脚本所在目录的上一级。
    ROOT="$(git -C "$(dirname "$0")" rev-parse --show-toplevel 2>/dev/null || true)"
    [ -n "$ROOT" ] || ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fi
if [ "$GATES" = 1 ]; then gate_check "$ROOT"; exit $?; fi
check "$ROOT"
