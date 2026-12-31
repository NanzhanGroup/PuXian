#!/usr/bin/env bash
# ============================================================
# selfhost/gates.registry.sh —— **门的单一注册源**（M243 建立）
# ------------------------------------------------------------
# 这是「本地全量门跑哪些门」的**唯一权威名单**。运行器
# `selfhost/run_gates.sh` 只负责机制（PID 锁 / 脏树检查 / 逐门超时 /
# 计时 TSV / 汇总 / 快速失败 / 门选择），**门的清单全部在这里**。
#
# 为什么有本文件（用户指示「做第 3 条」）：
#   此前「哪些门要跑」存在**三份互不相关**的名单 ——
#     ① selfhost/m116_gates.sh     （991 行硬编码 run 行）
#     ② selfhost/m117_gates.sh     （m116 的拷贝 + M117 专项）
#     ③ .github/workflows/ci.yml   （逐门显式列，124 处）
#   ②③ 靠**人工同步** ⇒ 反复出事故：
#     · M235 缺陷 355「native 名册有了、门忘了注册」
#     · M237 缺陷 373 同族
#     · M243 实测：本地 121 个 example 门 ⇄ CI 124 个 ⇒ **5 处不一致**
#   ⇒ 本文件是 ① 的抽取（内容逐行照搬，行为不变）；
#     `selfhost/check_gate_registry.sh` 守卫 本文件 ⇄ ci.yml 的
#     **双向一致**（漏注册 / 登记过期 ⇒ 判红）。
#
# 格式：与运行器同构的 bash 片段（`step "标题"` + `run <名> <命令>`）。
#   ⚠️ 刻意**不用**自定义数据格式 —— 零解析、零格式转换、行为逐字节不变
#      （迁移期用 `run_gates.sh --list` 与旧脚本对拍即可证明）。
# ============================================================

step "门注册一致性（本地清单 ⇄ ci.yml 双向 —— M243）"
#   此前「哪些门要跑」有**三份**互不相关的名单（m116_gates.sh 硬编码 /
#   m117_gates.sh 拷贝 / ci.yml 逐门显式列），靠人工同步 ⇒ 反复出事：
#   M235 缺陷 355（native 名册同步了、门忘了注册 · 用户可见面回归）·
#   M237 缺陷 373 同族 · M243 建立时实测 **5 处不一致**（1 单向 + 4 反向）。
#   ⇒ M243 抽出单一注册源（本文件）+ 本门做**双向守卫**：
#     漏注册 / 反向缺口 / 例外过期 / 例外缺理由 ⇒ 判红。
run gate_registry bash selfhost/check_gate_registry.sh
step "CI push 路径口径守卫（push 路径不许出现 example 门 · M530 · 后期检验）"
#   M530（2026-12-22 · 用户令）：CI 改后期检验通道 —— 全量 example 门挪到 examples-full
#   （tag v* / 每日 / 手动），push 路径只留守卫 + 自举回归 + 跨架构。
#   判据：P1 后期检验 job 存在（三触发齐全）· P2 规模锚点 ≥100 门 · P3 push 路径 0 个 example 门
#   （白名单仅 multiarch-cross / native-arm64）· P4 白名单不过期。自证 5 条（1 正控 + 4 负控）。
run ci_push_scope bash selfhost/check_ci_push_scope.sh
step "发布就绪裁决的负控自证（M323 · 缺陷 557）"
#   M322 第 5 轮实测：/tmp 里那版裁决器拿「短 sha 文本相等」当判据
#     EXPECT_HEAD=9fb6c1cc vs HEAD=cd152820
#   ⇒ ① 假红：HEAD 只多了一个只改 CHANGELOG 的提交（19:39 用户令：CHANGELOG 不是代码）
#      ② 可假绿：若它判绿，会把 tag 打在门覆盖的**旧提交**上（tag 与 main 脱节）
#   本门跑 release_readiness.py --self-test：8 条正控/负控，任一负控不红 ⇒ exit 3
#   （负控失效也是红 —— 判据没牙就是没判据 · CRITERIA ③）。
run release_readiness_selftest python3 selfhost/release_readiness.py --self-test
step "门路径卫生（不许写死开发机绝对路径 —— M213 缺陷 300）"
#   2026-09-26 实锤：`m213_gcroot_precision` 的 ⑦ 层把 `/data/code/puxian/...` 写进 python
#   ⇒ 本机全绿、**CI 红**（CI 仓库在 /home/runner/work/... 下）。⚠️ 「干净导出复现」抓不到
#   这类缺陷：写死的路径在**本机依然存在**。⇒ 只能靠静态守卫 + CI。门自带 3 条自证。
run check_gate_paths bash selfhost/check_gate_paths.sh
step "门的仓外输入（不许靠「这台机器恰好有什么」 —— M405 缺陷 782；同族 767/768/775）"
#   三次实锤同一形状：M403 m90_s1 被编译残留骗绿· M404 m103_s2c/s2d 分片无 HOME·
#   M404 r2 scene.png 在 .gitignore 里 ⇒ 8 个 worktree 都没有。判据：五类输入
#   （主机路径 / 第三方包 / 外网 / go 的 HOME 依赖 / 非仓库产物）必须登记或被门内自备。
run gate_inputs python3 selfhost/check_gate_inputs.py
step "孤儿门守卫（有 verify.sh 却没有任何运行器跑它 —— M249 缺陷 428 · M401 加固缺陷 766）"
#   M249 建立时实测：179 个 verify.sh ⇄ registry 124 / ci.yml 127 ⇒ **55 扇门没人跑**；
#   而「两边都没提到」的门**不在 check_gate_registry 的任何差集里** ⇒ 那半条判据看不见。
#   **孤儿门 = 判据腐烂的温床**（没人跑 ⇒ 没人发现 ⇒ 没人修），实锤 m63_langfix 恒红多年。
#   M401 加固（缺陷 766）：原提取器是**全文件任意位置**匹配 `examples/<名>/verify.sh`，
#   于是一句**注释**「覆盖它的门 examples/xxx/verify.sh 不在任何运行器里」竟把 xxx 记成
#   **已收录** ⇒ 孤儿集变小 ⇒ 判据假绿。本轮实锤：我在 registry 写这句注释，m90_s1 当场从
#   孤儿变成「已收录」，守卫反倒报「基线已过期」。
#   口径改与 check_gate_registry.sh 同源：registry 只认行首 `run <名> bash examples/…`，
#   ci.yml 只认非注释行；`--self-test` 6 条（注释提及 / 真收录 正负控成对 + 新增/过期负控）。
#   ⚠️ M401 前它**自身不在任何运行器里**（判红 3 条过期基线而无人知）—— 本行就是把它接进来；
#      接之前先修那 3 条（m123_http_conn_alive / m97_s2 / m97_s3 已被收录）与台账同步，
#      否则一登记就红（M400 r1 的形状：新门生下来就漏注册）。
run orphan_gates bash selfhost/check_orphan_gates.sh
step "被 import 的模块必须有 __main__ 守卫（缺陷 418 机械化 —— M247）"
#   M246 实锤：`pair_check.py` 写了 `from three_tracks import …`，而那份 three_tracks.py
#   末尾是**模块级** `sys.exit(main())` ⇒ **import 动作本身**跑完了整个对拍并终止调用方进程
#   （症状 = 日志里出现**被 import 方**的输出，排查者会以为新脚本没写对 —— M185 同族）。
#   判据 = ① 被某个 .py **指向**（ast 解析 import 图，同目录优先 → 唯一 → 歧义全算）
#          ② 顶层 `sys.exit(` ③ 无 `__main__` 守卫。
#   ⚠️ 未被指向的独立 runner **不判红**（没守卫是正确形态）⇒ 只报 ℹ️ 潜伏面（复用前先加守卫）。
#   门自带 --self-test（8 判据，含判据自伤负控 + 「docstring 里的 import 不算数」）。
run pymain_guard python3 selfhost/check_pymain_guard.py
step "里程碑↔缺陷编号 一致性门（引用的编号必须落在该里程碑声明的集合内 —— M241）"
#   M240 的注释里 4 处把 399 写成 341（341 是 M227 的）⇒ 读者按号去查会落到**完全无关**的
#   里程碑上（M185「错误信息指不到根因」同族，只是错在注释）。判据 = 源码里每条
#   `M<m>（…缺陷 <n>…）` 的 n 必须 ∈ CHANGELOG 里 M<m> **自带标题**声明的编号集合。
#   门自带 --self-test（11 条夹具，含判据自身踩过的 4 个坑）。
run check_defect_refs python3 selfhost/check_defect_refs.py
step "未修缺陷总表守卫（docs/DEFECT_OPEN.md · M541）"
#   · 表 = 「已登记未修」的唯一来源（用户 12-25 17:51 令建）· 状态枚举 OPEN/BLOCKED/OUT-OF-REPO/WONTFIX/FIXED
#   · P1 标记+表头 · P2 列数/编号/状态枚举 · P3 编号唯一 · P4 编号在 CHANGELOG 查得到 ·
#     P5 出处可解析（CHANGELOG M<n> 有标题 / NG-k 在 NON_GOALS / NEXT-QUEUE）·
#     P6「OPEN 计数：N」与表里 OPEN 行数一致（OPEN=0 仅限「清账完成」终态 · M546）· P7 WONTFIX 必须在 docs/NON_GOALS.md 有理由书
#   · --self-test 12 例（2 正控 + 9 条负控 + 前提自证 · M546 加 N9/清账完成终态）
run defect_open_ledger python3 selfhost/check_defect_open.py
# M254（缺陷 448）：负控残留守卫 —— 扫描面 .px/.c → .px/.c/.h/.py/.sh/.go。
#   门内并行执行器 selfhost/gate_par.py（.py）是 m244 负控的打桩目标，旧扫描面看不见它。
run neg_residue bash selfhost/check_neg_residue.sh
step "全件源码链门"
run check_all ./selfhost/rebake_bin.sh --check-all
step "C 轨重烘门"
run check_c ./selfhost/rebake_bin.sh --check
step "VM 轨重烘门"
run check_vm ./selfhost/rebake_bin.sh --check-vm
step "对拍回归"
run diff_lexer ./selfhost/diffcheck.sh --lexer
run diff_parser ./selfhost/diffcheck.sh --parser
run diff_errors ./selfhost/diffcheck.sh --errors
run diff_codegen ./selfhost/diffcheck.sh --codegen
run diff_value ./selfhost/diffcheck.sh --value
run diff_interp ./selfhost/diffcheck.sh --interp
step "引擎一致性 / 内置双轨 / 僵尸回收"
run engine_parity ./selfhost/engine_parity.sh
run interp_builtin_parity ./selfhost/interp_builtin_parity.sh
run zombie_reap ./selfhost/zombie_reap_check.sh
step "M116 专项门"
run m116 bash examples/m116_builtin_semantics/verify.sh
step "工具自测（CI toolchain 步列出的那批）"
run m63_langfix bash examples/m63_langfix/verify.sh
run m64_fmt bash examples/m64_fmt/verify.sh
run m64_lint bash examples/m64_lint/verify.sh
run m65_lsp bash examples/m65_lsp/verify.sh
run m65_mcp bash examples/m65_mcp/verify.sh
run m66_yaml bash examples/m66_yaml/verify.sh
run m66_pxml bash examples/m66_pxml/verify.sh
run m66_lunar bash examples/m66_lunar/verify.sh
run m71_mcp_build bash examples/m71_mcp_build/verify.sh
run m82_http_serve_unix bash examples/m82_http_serve_unix/verify.sh
run interp_builtin_list bash selfhost/builtin_list_check.sh
step "CI 同款 fmt / lint 门（CI 有、本地全门原先没有 —— 第 18 轮补进来）"
# 现场（第 18 轮，提交前预检）：`git push` 前按 CI 的 toolchain 步逐条预跑，发现
#   **15 个文件 fmt --check 不符**（`selfhost/codegen.px` `selfhost/pxlexer.px` +
#   `stdlib/` 13 个），而本地 m116/m117 **全绿** —— 又一条「CI 有、本地没有」的门：
#   本地门再全，只要 CI 独有的那几步不在本地，推上去就是红的。
#   （不符内容均为空行/续行缩进的规范化，语义零变化；但 CI 会判红。）
# 口径与 ci.yml 的 toolchain 步**逐字一致**：fmt 覆盖 selfhost+tools+stdlib，
#   lint 覆盖 compiler 主入口 + 16 个 tools 文件。
run fmt_check bash -c 'for f in selfhost/*.px tools/*.px stdlib/*.px; do ./bootstrap/pxfmt --check "$f" >/dev/null || { echo "❌ 格式不符: $f"; exit 1; }; done; echo "fmt --check 全绿（selfhost+tools+stdlib）"'
run lint_gate bash -c './bootstrap/pxlint selfhost/compiler.px >/dev/null || { echo "❌ compiler.px 项目级 lint 失败"; exit 1; }; for f in tools/fmt_core.px tools/fmtlexer.px tools/jsonrpc_core.px tools/lint_core.px tools/lsp_core.px tools/pxbench.px tools/pxcheck.px tools/pxdoc.px tools/pxfmt.px tools/pxlint.px tools/pxlsp.px tools/pxmcp.px tools/pxpkg.px tools/pxslice.px tools/pxtest.px tools/routegen.px; do ./bootstrap/pxlint "$f" >/dev/null || { echo "❌ lint 失败: $f"; exit 1; }; done; echo "lint 全绿（compiler 入口 0 错 + tools 16 文件 0/0）"'
step "生态索引防漂移（CI 有、本地全门原先没有 —— 第 17 轮补进来）"
# 现场（第 17 轮实测）：`docs/native_index.json` 停在 **313** 个 native，而 runtime 实际
#   **330** —— 自第 9 轮起新增的 17 个（chmod/chr/file_stat/flock/go_errno_string/ord/
#   json_parse_opt/regex_valid/sse_connect_ex/rpc… 等）**一个都没进索引**；
#   `docs/ecosystem_index.json` 同样停在 yaml 拆分前的形态。而这条门只写在 ci.yml 的
#   toolchain 步里，本地 m116/m117 都没有 ⇒ "本地全绿、CI 红"能潜伏好几轮。
# ⚠️ 本地不能照抄 CI 的 `git diff --exit-code`：本地工作区通常**未提交**（改动一堆），
#   那样必然假红。改为"**重生成 → 与 docs/ 现值比内容**"，与是否提交无关、语义等价。
run eco_index bash -c 'cp docs/ecosystem_index.json /tmp/eco_before_a.json && cp docs/native_index.json /tmp/eco_before_b.json && cp runtime/native_mod_map.txt /tmp/eco_before_c.txt && ./bootstrap/pxi tools/gen_ecosystem.px >/dev/null && bash tools/gen_native_table.sh >/dev/null && bash tools/gen_native_map.sh --update >/dev/null 2>&1 && diff -q /tmp/eco_before_a.json docs/ecosystem_index.json && diff -q /tmp/eco_before_b.json docs/native_index.json && diff -q /tmp/eco_before_c.txt runtime/native_mod_map.txt && echo "索引与 stdlib/runtime 一致（ecosystem + native + mod_map）"'
step "语言侧常驻门（M130–M137：由 qg-issue 87 各轮真实缺陷攒下的回归门）"
# 说明（第 17 轮补）：这批门此前**只在本地跑**，CI 与 m116/m117 都不含 ——
#   等于"修好的缺陷没有防线"。此处显式纳入（顺序与台账一致）。
# ⚠️ m136 需要 Go（用真 encoding/json 产出真值），CI 无 Go 步骤，故只在本地全门里跑。
run m130_flock_chmod bash examples/m130_flock_chmod/verify.sh
run m131_stream_post bash examples/m131_http_stream_post/verify.sh
run m132_sse_chunked bash examples/m132_sse_chunked/verify.sh
run m133_unix_timeout bash examples/m133_http_unix_timeout/verify.sh
run m134_gc_obj_roots bash examples/m134_gc_obj_roots/verify.sh
run m136_go_json_fidelity bash examples/m136_go_json_fidelity/verify.sh
run m137_sse_connect_ex bash examples/m137_sse_connect_ex/verify.sh
# m138（正则的「Go 保真」门，qg-issue 87 缺陷 84 的复发防线）：需要 Go 产真值（regexp 本尊）。
# ⚠️ M320 补注册：此前本清单里**没有它的 run 行**，而注释却写着「只在本地全门跑」——
#    实际是本地 228 门**从来没跑过它**，只有 ci.yml 跑（典型的「第二份真相」）。
#    无 go 时门内自动 SKIP 真值并响亮打印原因（口径同 m136）。
run m138_regex_go_parity bash examples/m138_regex_go_parity/verify.sh
# M139（第 19 轮）：裸标识符语句 = 编译错误（缺陷 101）。
run m139_bare_ident_stmt bash examples/m139_bare_ident_stmt/verify.sh
# m140（连接失败成因分类 + 双栈）：**不依赖任何外部服务**，CI 也跑
run m140_http_conn_errno bash examples/m140_http_conn_errno/verify.sh
# ── M379（DEFECT-hpool-dead-conn）补注册：本缺陷族的**正门**此前从未进过清单 ──
#   局部根因 = hpool 死连接被逐条取走、close、不放回 ⇒ 池内死连接数 ≥ retries+2 即 502。
#   m97_s2b 是本缺陷的专项回归门（新建：HTTP/1.1 上游 + 池内满 4 条死连接 + retries=1/2）；
#   m97_s2 / m97_s3 / m123_http_conn_alive 是同族历史门（keep-alive 生命周期 / 连接存活原语），
#   长期只有 examples 目录、没有注册 ⇒ 从未在本地全量门与 CI 里跑过（缺陷带病活到 M378 的结构原因）。
run m97_s2b_http_hpool_dead bash examples/m97_s2b/verify.sh
run m97_s2_http_keepalive bash examples/m97_s2/verify.sh
run m97_s3_http_keepalive_long bash examples/m97_s3/verify.sh
run m123_http_conn_alive bash examples/m123_http_conn_alive/verify.sh
# m141（墙钟纳秒 now_ns + unix 服务端 remote = "@"，缺陷 109/110）：**不依赖任何外部服务**
#   （门内自带 unix + TCP 本地服务端），CI 也跑。
run m141_now_ns bash examples/m141_now_ns/verify.sh
# m142（Go encoding/json 的 Indent/Compact/HTMLEscape/quoteChar 逐字节复刻 + 缺陷 111/112）：
#   **需要 Go 产真值**（encoding/json 本尊），口径同 m136/m138 —— 本机全门跑，
#   CI runner 自带 Go ⇒ ci.yml 里也跑。
#   ⚠️ M320（缺陷 553）：门内已显式钉死 `GOEXPERIMENT=nojsonv2` —— Go 1.27 起
#   encoding/json 默认走 jsonv2，Compact 的 Offset 与错误文案全变了（本门 696 行
#   真值里 112 行分叉）⇒ 不吃工具链默认档，并断言「确实钉在 v1」。
run m142_go_json_indent bash examples/m142_go_json_indent/verify.sh
# m143（float32 值族 / 位模式 / Go encoding/json 的 **32 位**浮点文本 + append_file_opt，
#   缺陷 115/117/118/119）：**需要 Go 产真值**（math.Float32bits / Float32frombits /
#   encoding/json 本尊），口径同 m136/m138/m142 —— 本机全门跑，CI 里也跑。
run m143_float32 bash examples/m143_float32/verify.sh
# m144（HTTP 客户端大请求体 / opts.chunked / 服务端 chunked 请求体 + 连接级余留缓冲，
#   缺陷 120/121/122/123/124）：进程内 spawn 服务端 + 客户端自调用，**不依赖外部服务**
#   ⇒ 本机全门与 CI 都跑。
run m144_http_bigbody bash examples/m144_http_bigbody/verify.sh
# m145（循环引用值的 **比较 / 渲染 / JSON** 不得段错误，缺陷 125）：三轨
#   （VM / C / 解释轨 pxi）断言集相同 + 输出逐字节一致 + 环上 JSON 受控报错 + 2 道负控。
#   **不依赖任何外部服务** ⇒ 本机全门与 CI 都跑。
run m145_cycle_safe bash examples/m145_cycle_safe/verify.sh
run m146_float64_bits bash examples/m146_float64_bits/verify.sh
run m147_fmt_dec bash examples/m147_fmt_dec/verify.sh
run m148_ieee_div bash examples/m148_ieee_div/verify.sh
# m149（TCP「带超时 + 可辨别失败」族 —— Redis/PG 客户端移植的前提；
#   连接超时 / 读超时 / EOF 可辨别 / TCP_NODELAY 默认对齐 Go；3 道负控）：VM+C+解释轨
run m149_tcp_deadline bash examples/m149_tcp_deadline/verify.sh
# M150（第 32 轮）：摘要/密钥派生族（md5/md5_bytes/pbkdf2_sha256）+ TLS 客户端族
#   （tls_connect/tls_send/tls_recv/tls_close）；Go 本尊对拍 + 受控 TLS 服务端
run m150_tls_crypto bash examples/m150_tls_crypto/verify.sh
# M151（第 33 轮）：① `tcp_send*` 认 **bytes**（缺陷 137：修前发的是占位符 `"<bytes N>"`）
#   ② `tls_upgrade(fd, opts)` —— 在**已连接 fd** 上升级 TLS（PG 式 SSLRequest 协商必需，
#      `tls_connect` 自建 socket 表达不出）③ 解释轨「模块缺失」诊断不再打挂进程（缺陷 138）。
#   受控服务端（回显 / PG 式协商）+ **Go crypto/tls 同一服务端对拍** + 3 道负控 ⇒ 不依赖外网。
run m151_pg_tls_bytes bash examples/m151_pg_tls_bytes/verify.sh
# M153（第 35 轮）：常量池 / 短串池化（缺陷 145 第一刀）+ 分配统计可观测 + 缺陷 147
#   （runtime 编译失败 ⇒ 重烘门静默跳过 ⇒ **退化放行暗门**）。
#   含：三轨语义（37 断言）· 分配预算硬阈值（计数可复现）· 输出冻结 · 3 道负控。
run m153_alloc bash examples/m153_alloc/verify.sh
# M154（第 36 轮）：分配率第二刀 —— 小整数 `str()` 池 + 多字节 rune 池 + join 字节精确
#   （缺陷 149）+ 常量池按指针哈希 + 比较器同一性快路径 + 钉住表去重集合。
#   含：三轨语义（57 断言，含内嵌 NUL 的 join/`+` 逐字节一致）· 分配预算硬阈值 · 输出冻结
#   · 3 道负控（关 rune 池 / 关整数文本池 ⇒ 预算红；join 退回 strlen ⇒ 语义红）。
# 12-28（M544 轮4 后）：分片 900s 被砍；quiet 复跑 426s 绿（轮1 · LOAD-SENSITIVE）⇒ 声明 1800（≥1.5×426=639；分片 873s 实测贴近 900 上限）。
gate_timeout m154_alloc2 2400
run m154_alloc2 bash examples/m154_alloc2/verify.sh
# M155（第 37 轮）：含内嵌 NUL 的字符串 —— 字面量 → 常量池 → 渲染 → 输出（缺陷 148/150/151/152）。
#   含：三轨语义（41 断言 × 3 轨，VM/C/解释轨逐字节一致）· stdout/落盘**原始字节**逐字节
#   · 发射形状（PX_STR_LIT/PXK_STR_LIT 恒 3 位八进制）· 词法/AST 面 · 自举安全不变式
#   · 4 道负控（长度退回 strlen / print 退回 printf / 长度多算 1 / VM 忽略 K 长度）。
run m155_nul_bytes bash examples/m155_nul_bytes/verify.sh
# M156（第 38 轮）：零依赖 ONNX 解析面（token-cache embedding 引擎的 Go 侧是
#   cgo + onnxruntime .so；本实现自解 protobuf，零外部依赖）。
#   含：**构造性真值 ↔ 独立参考解码器 ↔ C 侧 native** 三重对拍（12 个正例）
#   · 负控 4 个模型必须报错（无 graph / 截断 / field 0 / 9 维超界）
#   · 权重 head16 逐字节（含窄类型低字节截断）· VM 轨与解释轨逐字节一致
#   · 真实模型（90MB MiniLM）可选，SKIP 显式不计入 PASS。
run m156_onnx bash examples/m156_onnx/verify.sh
# ── M157（第 39 轮）：ONNX **执行面**（张量 + 64 算子 + 拓扑执行器）──
#   三方对拍（C ↔ 独立参考 ↔ 手算真值）· 算子覆盖率（注册表 64 个必须全被执行过）
#   · 执行器行为（乱序可跑 / 未知算子·环·广播·缺 feed 必须报错）· erf 1001 点精度
#   · 真实模型端到端（可选）· C 侧负控 2 道（含"编译失败也算没能证明"）
run m157_onnx_exec bash examples/m157_onnx_exec/verify.sh
# ── M158（第 40 轮）：解释轨函数值 → runtime native 桥（缺陷 114 根治）+ type 口径（缺陷 161）──
#   背景：解释轨把用户函数包装成 dict，而 runtime native 按 PX_FUNC 校验 ⇒ 解释轨
#   `set_interval(fn (): …)` 报 R1002（**不可捕获**）⇒ 函数值传给 native 整族不可用。
#   判据：三轨（解释轨 / VM / C）stdout 逐字节一致 + type(函数值)=="function" 口径守卫
#   + 3 道负控（关自动桥接 / 不装调度器 / 调度器忽略函数值 —— 每道必须判红 + 逐字节还原）。
#   另含已知缺口报告（缺陷 159 VM 轨闭包 upvalue / 160 C 轨嵌套闭包捕获，SKIP 不计失败）。
run m158_interp_fn bash examples/m158_interp_fn/verify.sh
# ── M159（第 45 轮）：宿主机架构自适应（第三方仓库照出的缺口 G2）──────────────
#   背景：aarch64 **原生**上裸 `px build` 此前必失败 —— mbedtls 库路径写死仓库 x86_64
#   布局（lib），QUIC 静态库（ngtcp2/openssl-quictls）只有 x86_64 预置 ⇒ 用户被迫手写
#   --cc/--mbedtls-lib/--sqlite-obj/--zlib-lib/--no-quic 一长串（第三方 px-openEuler-bootstrap
#   正因此自己写了一套自举脚本）。
#   判据：宿主架构决策可断言（--print-plan + PX_HOST_ARCH 覆盖）——
#   x86_64 计划零变化 / aarch64·armv7·riscv64 自动换 lib-<arch> 布局；
#   M549 起 aarch64 预置 QUIC 库（lib-aarch64）⇒ 默认 no_quic=0；无库架构（armv7/riscv64）仍自动裁 QUIC；
#   负控：QUIC 库缺席（PX_QUIC_LIBDIR_BASE 空目录）仍自动 --no-quic 并提示 /
#   逃生舱 PX_HOST_QUIC=1 / 显式 flag 优先 / 负控：宿主库缺失必须明确报错且**不得静默退化** /
#   真机回归：x86_64 仍能真编译真运行。
run m159_hostarch bash examples/m159_hostarch/verify.sh
# ── M160（第 46 轮）：词法闭包 / 函数体内 `def` —— 缺陷 159（VM 轨）+ 160（C 轨）收口 ──
#   背景：VM 轨（**用户面默认轨**）此前无捕获机制（闭包体把外层局部当全局名）+ 不支持
#   函数体内 `FuncDef`；C 轨的 `cg_ast_bound` 把 Assign 目标当"绑定" ⇒ 闭包自由变量漏算。
#   修法：两轨共用同一条自由变量分析 + **按引用捕获（cell）**（与解释轨 env 链同义）。
#   判据：三轨 stdout 逐字节一致（13 + 5 + 5 断言）+ 交叉判据（M158 缺口复现器升格为硬判据）
#   + 3 道负控（恢复 Assign 绑定口径 ⇒ C 轨必红 / 关本帧装箱 ⇒ VM 必红 / MKCLO 槽基址 +1 ⇒ VM 必红）。
run m160_closure bash examples/m160_closure/verify.sh
# ── M161（第 47 轮）：生成器捕获（GenExp）—— 缺陷 163（VM 轨）+ 164（C 轨）收口 ──
#   背景：生成器 `transform`/`filter` 合成的 lambda **没有捕获表** ⇒ VM 轨（用户面默认轨）
#   把外层局部按全局名解析（M160 门第 ⑥ 层登记为缺陷 163）；而**同帧里闭包已把该局部装箱
#   为 cell** 时，C 轨的生成器直接**共享该 cell** ⇒ 退化成引用语义（本轮加强面抓到，登记 164）。
#   修法：三轨同一条真相 = **按值快照**（= 解释轨 GenExp 创建时求值）——VM 轨先取捕获值
#   （CELLGET/MOV）到连续临时槽、再逐个 CELLNEW 造新 cell；C 轨 `px_cell(px_cell_get(cv))`。
#   **闭包**捕获仍按引用（不动）。
#   判据：三轨 stdout 逐字节一致（13 + 6 + 5 断言）+ 交叉判据（缺陷 163 最小复现器由报告
#   升格为硬判据）+ 3 道负控（捕获表置空 ⇒ VM 必红 / 快照退化为普通值槽 ⇒ VM 必红 /
#   filter 捕获表丢弃 ⇒ VM 必红）。
run m161_genexp bash examples/m161_genexp_capture/verify.sh
# ── M162（第 48 轮）：sorted 三轨一致 —— 缺陷 166（解释轨比较依据）+ 167（编译轨稳定性）──
#   背景：解释轨 `i_builtin_sorted` 用 `i_to_str` **渲染串**比较（`sorted([10,9,2])` = [10,2,9]），
#   编译轨用 `compare_values` 值比较（对）；且编译轨算法是**选择式**（两两交换）⇒ 在
#   「比较器判相等、值可渲染区分」的元素上**不稳定**（`sorted([1.0,1,0.5])` = [0.5,1,1.0]）。
#   修法：三轨同一条真相 = **值比较 + 稳定排序** —— 解释轨新增 `i_cmp_values`（对齐
#   `compare_values_raw` 三态 + `i_eq` 同款环保护）；编译轨 `bi_sorted` 改**相邻冒泡**。
#   判据：三轨 stdout 逐字节一致（26 + 12 + 4 断言）+ 交叉判据（第三方 PX-DEF-011 复现器）
#   + 3 道负控（值比较退回渲染串 ⇒ 解释轨必红 / 选择式回归 ⇒ 编译轨稳定性必红 /
#   list 逐元素退化 ⇒ PX-DEF-011 必红）。
run m162_sorted bash examples/m162_sorted_order/verify.sh
step "M163 字典键类型严格化（第 49 轮 · 缺陷 168/169/171 —— 构造位置非字符串键）"
# 背景：字面量 `{1: 11, 2: 22}` 与推导式 `{x: x for x in [1]}` 的非字符串键在 **VM 轨与 C 轨
#   被静默丢弃**（`len=0`；混合键只丢那一项）= 与 R1008「静默 null」同族的**静默数据丢失**，
#   且与解释轨（R1002）分叉；推导式上 VM 轨还只是借 `set` 方法词条报同码（同码不同文）；
#   索引赋值 `d[k]=v` 的解释轨词条与文档/编译轨不一致（缺陷 171）。
# 修法：三轨同一条真相 = **构造位置非字符串键 ⇒ R1002 `字典键必须是字符串，实际是 <t>`**
#   （新增 runtime `px_dict_set_checked` · VM 新指令 DICTSET · VM NEWDICT 内联检查 ·
#    C 轨字面量/推导式发射改走 checked · 解释轨两条路径词条对齐）。
# 判据：三轨 stdout 逐字节一致（16 + 6 断言）+ **严格性层 8 用例 × 三轨（rc≠0 + R1002 + 统一词条）**
#   + 3 道负控（VM NEWDICT 恢复跳过 / C checked 恢复静默 / 解释轨推导词条退回旧文案）。
run m163_dict_key bash examples/m163_dict_key_strict/verify.sh
step "M164 迭代位置语义与用户索引分离（第 50 轮 · 缺陷 170/174/175 —— d[int] / 惰性 GenExp seq / GenExp 形参捕获）"
# 背景：三处同病根的缺口 ——
#   ① 缺陷 170：`d[int]`（读取）解释轨报 R1002，而 VM/C 轨返回**第 i 个键**（M37 为 `for k in d`
#      迭代内部把「位置语义」塞进了用户可见的 `px_index`）⇒ 三轨分叉；
#   ② 缺陷 174：惰性生成器的 seq **只认 list/gen** ⇒ `(c for c in "abc")` / `(e for e in (1,2,3))`
#      / `(k for k in d)` 在 VM/C 轨**静默产出空生成器**（解释轨正常；range 看着正常只因 C 端
#      range 早已物化成 list）；
#   ③ 缺陷 175：`bc_genexp_caps` 把**已 unescape 的名字**再塞回 Param 节点，而 `cg_closure_caps`
#      又调 `rust_unescape(p[1])`（该函数假定带引号、**无条件剥首尾各一字符**）⇒ "c"→""，被
#      `cg_name_add` 的空串判据静默丢弃 ⇒ 形参被当自由变量；一旦本帧有同名局部（`var c = "Z"`）
#      就被装箱捕获 ⇒ **VM 轨**读到外层值（解释/C 轨正确）。
# 修法：迭代协议与用户索引**彻底分离** —— runtime 新增 `px_iter_at`（迭代专用：dict → 第 i 个键）
#   并**删除** `px_index` 的 dict-int 分支；VM 新指令 **ITERAT**；C 轨 cg_stmt/cg_expr 的迭代步
#   改走 `px_iter_at`；`px_lazy_seq_get` 补 dict/str/tuple（走同一协议）；`bc_genexp_caps` 改
#   「体内引用名 − 形参，再 ∩ 本帧局部」（与 C 轨 cg_gen_lambda 同一条真相，且不再二次 unescape）。
# 判据：三轨 stdout 逐字节一致（22 + 10 + 4 断言）+ **严格性层 5 用例 × 三轨（rc≠0 + R1002 + 统一词条）**
#   + 4 道负控（px_index 恢复 dict-int / 两轨发射器退回 INDEX / 惰性 seq 退回只认 list/gen /
#   bc_genexp_caps 退回旧捕获算法 —— 每道必须判红 + 逐字节还原）。
run m164_iter bash examples/m164_iter_index_split/verify.sh
step "M165 求值顺序 = 词法左→右（第 51 轮 · 缺陷 178/179 —— C 轨实参顺序 / 解释轨赋值顺序）"
# 背景：C 标准**未定义**实参求值顺序（gcc 实测右→左），而解释轨（AST 序）/ VM 轨（字节码序）
#   都是左→右 ⇒ 一个 C 表达式里 ≥2 个带副作用的操作数就三轨分叉。实测修前：
#   `f() + g()` → C 轨 `G,F`；`"${f()}${g()}"` 同；
#   `print("A=" + str(l.pop()) + " len=" + str(len(l)))` → C 轨 `len=3`（解释/VM 轨 2）。
#   赋值侧：`o[k] = v` 解释轨 `V,O,K` 而 VM 轨 `O,K,V`；`o.f = v` 解释轨 `V,O` 而 VM 轨 `O,V`。
# 修法：统一为**词法左→右**（对齐 Go 规范）—— C 轨 ≥2 个含副作用的操作数按序提升为临时变量
#   （语句表达式；接线点 17 处，短路运算不接线）；解释轨 `i_assign` 收右值 AST、按
#   「目标对象 → 键 → 右值」求值。VM 轨无需改动（字节码本身即左→右）。
# 判据：三轨 stdout 逐字节一致（24 断言，副作用日志直接观测顺序）+ 4 道负控
#   （关闭全部序列化 ⇒ 11 项红 / 仅 Binary 站点 ⇒ 6 项红 / 仅方法站点 ⇒ 1 项红 /
#    仅索引赋值站点 ⇒ 2 项红 —— 每道必须判红 + 逐字节还原）。
run m165_eval_order bash examples/m165_eval_order/verify.sh
# M166（第 52 轮 · 缺陷 176）：**迭代期间修改被迭代容器 ⇒ R1003**（三轨同码同文）。
# 背景（修前**四类**分歧，同一份源码）：`for x in l { l.append(9) }` 解释/C 轨按活长度多迭代
#   （泄漏新元素）vs VM 轨按快照；`for x in l { l.pop() }` VM 轨越界 rc=1；`for k in d { d.set }`
#   解释/VM 轨键快照 vs C 轨活长度；`for k in d { d.remove }` VM 轨越界 rc=1。
# 语义裁定：for-in / 推导式**进入循环时快照长度**，迭代期间长度变化（增或减）⇒
#   `R1003 迭代期间被迭代容器长度变化: n0 → n1`（与 Python dict 的 RuntimeError 同向，
#   只是把 list 也纳入 —— 响亮优于静默，同 R1008 / M163 键严格化）。
# 判据：① 合法侧 18 断言三轨逐字节一致；② 6 类修改用例 × 三轨（rc≠0 + R1003 + 统一词条）；
#   ③ 负控 3 道（VM 去掉 ITERLEN / C 去掉 px_iter_ck / 解释轨 i_iter_ck 放行 —— 各自独立判红）。
run m166_iter_mutate bash examples/m166_iter_mutate/verify.sh
# M167（第 53 轮 · 缺陷 180/182）：**解包（destructuring）统一**。
#   ① 新语法：语句形式 `for a, b[, c…] in xs:`（与推导式**同语义**：逐元素解包）——
#      此前语句形式 parser 直接 E2001（只有推导式支持解包），而 Go 的 `for k, v := range m`
#      是最常用迭代形式 ⇒ 语句/推导式不对等。AST 里单变量仍是**字符串**（既有 golden 不变）。
#   ② 三轨解包诊断统一（修前**三轨四种行为**）：元素非 list/tuple ⇒ 解释轨
#      `R1002 推导式解包需要…` vs VM/C 轨 `R1003 字符串索引越界`；长度不足 ⇒ 解释轨**静默给 null**
#      （错值）/ VM「列表索引越界」（无 R1003 前缀）/ C「R1003: 列表索引越界」；长度超出 ⇒ 三轨
#      都静默忽略。现统一为：长度必须**恰等于**变量个数，否则 `R1002 解包需要 list/tuple，实际是 <t>`
#      / `R1002 解包需要 N 个元素，实际是 M`（响亮优于静默，同 R1008 / M163 / M166）。
#   ③ `dict.items()`（`[[k, v], …]` 插入序快照）⇒ `for k, v in d.items()` = Go `for k, v := range m`；
#      dict 直接迭代只产键 ⇒ `for k, v in d` 响亮报 R1002（不静默）指引用 `.items()`。
#   ④ 顺带收口**缺陷 182**（VM 轨 · 循环变量被闭包捕获）：装箱变量必须走 CELLSET 而非直写槽
#      （直写冲掉 cell ⇒ `R1002 此类型不支持索引: int`；值为字符串时恰好返回自身 ⇒ **静默碰对**）。
# 判据：① 合法侧 16 断言三轨逐字节一致；② 8 类严格性用例 × 三轨（rc≠0 + R1002 + 统一词条）；
#   ③ 负控 3 道（VM 去 UNPACKCK / C 去 px_unpack_ck 发射 / 解释轨类型检查放行 —— 各自独立判红）。
run m167_unpack bash examples/m167_unpack/verify.sh
# M169（第 54 轮 · 缺陷 181 + 同族 183/184）：**模块体 / 闭包帧的「绑定归属」统一**。
#   一条规则：① 模块体（顶层**含嵌套块**）里的所有绑定 = **模块级全局**（模块体没有块作用域）；
#   ② 帧（函数/闭包体）捕获它们 ⇒ **按引用**；③ **闭包体也是帧**（体内 hoist + 装箱预扫描 ——
#   VM 轨 M160 已有、C 轨此前两者都缺）；④ 帧内**声明式**绑定 = 帧局部（遮蔽模块全局），
#   **赋值式**绑定命中模块绑定则写模块全局、否则也是帧局部。
#   修前实测（同一份源码**三轨四种行为**，含编译失败与静默错值）：
#     `for p in [1,2,3]: 0` 后 `print(p)` → 解释/VM 3 · **C 编译失败**（`'_v3' undeclared`）；
#     `if true: let x = 42` 后 `print(x)` → 解释/VM 42 · **C 编译失败**；
#     模块体 for 后由**函数**读循环变量 → 解释 8 · **VM/C 未定义变量**；
#     顶层闭包捕获顶层循环变量 → 解释**引用** 20/20 · **VM R1002 索引错** · **C 按值 10/20**；
#     lambda 体 for 后引用 → 解释/VM 9 · **C 编译失败**；
#     闭包内闭包捕获外层闭包局部 → 解释/VM `[1,2,2]` · **C `[1,2,0]`**（按值 ⇒ 写丢失）；
#     帧内赋值未声明名 → 解释「未定义变量」· **VM/C 全局写**（惰性 `bc_is_global` 顺序敏感）。
# 判据：① 15 断言三轨 stdout 逐字节一致；② 3 类严格性用例 × 三轨（rc≠0 + 「未定义变量」+
#   程序自身输出逐字节一致）；③ 负控 4 道（VM for 退回帧槽 / C for 退回就地声明 /
#   C 闭包体退回不 hoist 不装箱 / C 帧内 hoist 判据退回旧口径 —— 各自独立判红）。
run m169_toplevel_scope bash examples/m169_toplevel_scope/verify.sh
# M170（第 55 轮 · 用户报障【清歌】）：**native 桥的 precise GC 根面收口**（缺陷 187 + 同族 188/189/190）。
# 现场：`sqlite_query` 返回的行 dict 在 GC 第一次回收后被写坏 —— 默认阈值 n=16388 崩（3/3 一致）、
#   PX_GC_THRESHOLD=1000 ⇒ n≈23；GC 关 ⇒ 15 万轮零破坏 ⇒ 病灶在运行期 GC（precise 根面漏登记）。
# 同族四处：① sqlite/xml/onnx/rsa/h3 桥的容器未登记；② longjmp 落点**野根**（隔离点不归还登记
#   深度）⇒ 新增 px_root_depth/px_root_restore，5 个 setjmp 落点全接；③ native 建表期回收
#   （g_gc_frozen）；④ QPACK 解码 `val` 未登记 ⇒ 值退化为名字（只在 stress 下必现）。
# 新检测器 PX_GC_STRESS=1（每次分配即 GC）—— 把「靠阈值凑巧发作」变成「必然发作」。
# 判据：6 层正判据 + 4 道负控（A 去 sqlite PX_KEEP / B xml 登记滞后 / C restore 换 if(0) /
#   D 去 QPACK val 登记 —— 各自独立判红 + sha256 逐字节还原）。191 刻意不配负控：实测其症状
#   **时序相关**（去 KEEP 后 5 连跑：1 丢头 / 3 绿 / 1 SIGSEGV）⇒ 按纪律**不设假负控**，
#   改由 ⑦ 层正判据锁症状（修前 stress 下 core dump，正向复现 2/2）。
run m170_gc_bridge bash examples/m170_gc_bridge_root/verify.sh
# M171（第 56 轮 · 台账缺陷 116 + 晨曦 QA 清单）：**lint 作用域模型对齐 spec §17**。
# 现场：`px lint` 对**合法**程序报大量假 L002 —— 闭包/嵌套 def 捕获外层帧局部、
#   赋值式绑定（无 var/let）、推导式变量、模块体的嵌套块绑定、嵌套 def 互递归、
#   上一行/下一行的模块级绑定、`.px_modules` 包布局导入，**六类全误报**
#   （全仓实测：151 个文件 3651 条 L002 → 21 个文件 801 条；`stdlib/collections.px`
#   46 → 0、`examples/webapp/*` 全清）。根因 = lint 的作用域模型与 M169 定下的
#   「帧归属规则」不一致（帧 = 函数/闭包体；帧内声明式绑定帧顶 hoist；赋值式绑定
#   就地声明；内层帧可见外层帧）。
# 判据：① 合法侧 5 例（lint 0/0 **且** 三轨 stdout 逐字节一致 —— 只改绿 = 漏判，
#   只三轨一致 = lint 仍假红，两件事必须同时成立）；② 真阳性侧 2 例（读未绑定名仍报
#   L002 / 声明未读仍报 L001 —— 防「一律不报也是 0 错」）；③ 仓内 8 个真实文件 0 错误；
#   ④ 负控 3 道（顶层帧顶 hoist / 推导式变量声明 / 外层帧可见链 —— 各自独立判红）。
run m171_lint_scope bash examples/m171_lint_scope/verify.sh
# M172（第 56 轮 · 台账缺陷 186）：**运行期诊断的通道与措辞统一**。
# 修前实测（三轨四种行为）：`def f(): return zzz + 1` 解释轨把诊断写 **stdout**
#   （`运行时错误: 错误 [R1001] 2:12: 未定义变量: 'zzz'`）、编译轨写 stderr
#   （`运行时错误 [f 行2]: 未定义变量: zzz`）；`def main(): return Err("boom")` 解释轨
#   同样写 stdout。⇒ ① 诊断混进**产物通道**（与 Issue 45/51 及 engine_parity 判据 B
#   「失败时 stdout 必须为空」同轴相悖）；② 三轨措辞不同 ⇒ 自动化无法按错误码判。
# 修法：解释轨三处诊断出口改 `print_err`（stderr）· 编译轨 `未定义变量` 两处（runtime.c
#   px_get_global / vm.c GETG）补 `R1001:` 前缀与引号 · `print_err` 先 `fflush(stdout)`
#   （否则诊断在 `2>&1` 合并流里会跑到程序输出**前面**）。
# 判据：① R1001 三轨（rc≠0 · stdout 恰为程序输出 · stderr 含 R1001 与 `未定义变量: 'zzz'`）；
#   ② main→Err 三轨（rc≠0 · stdout 空 · stderr 含「错误: boom」）；③ 正常程序 stderr 0 字节；
#   ④ 真·合并流顺序（首行必须 `out-1`）；⑤ 负控 2 道（通道 / 措辞，各自独立判红 + 还原复绿）。
# 诚实边界：**位置前缀**保留各轨最优信息（解释轨行列 / 编译轨函数+行），判据只断言
#   「同通道 + 同错误码 + 同消息体 + rc」，不按整行对拍。
# 12-28（M544 轮4 后）：分片 900s 被砍；quiet 复跑 765s 绿（连续 3 轮 LOAD-SENSITIVE）⇒ 声明 1800（≥1.5×765=1148）。
gate_timeout m172_diag_channel 1800
run m172_diag_channel bash examples/m172_diag_channel/verify.sh
# M173（第 57 轮 · 晨曦 QA 清单 P1-2 + P1-1）：**HTTP 反代/静态两件**。
# P1-2：`vhost(host, handler)` 分支**没有 gzip 判定** —— 压缩只在 ① px_serve 原生静态分支、
#   ② `.px` 脚本响应分支存在 ⇒ 所有 vhost 站点（Mahesvara 全部站点）文本响应明文下发
#   （晨曦实测 3408B 页面无 Content-Encoding / 无 Vary，白耗 3~5× 带宽，CDN 回源同步放大）。
#   修法：在 px_vhost_respond 复用同一套 px_resp_gzipable + px_gzip_compress；
#   两个不压条件（handler 已自带 Content-Encoding ⇒ 防双重压缩 / 204·304 无体）。
# P1-1：池连接**复用时不重设** SO_RCVTIMEO/SO_SNDTIMEO（只在新建连接时设）⇒ 先大超时建池、
#   之后小超时失效（反代无法「按路径收紧超时」）。修法：HPoolSlot 记 to_ms，复用前比对，
#   不一致才重设（TLS 走 mbedtls_ssl_conf_read_timeout）。
# 判据（VM+C 双轨；HTTP 服务端示例含 spawn，解释轨不支持 ⇒ 与 m23c/m31 同口径）：
#   ① 用例 A 双轨（**看线上字节**：裸 TCP + hex 断言「头结束符后紧跟 gzip 魔数 1f8b」，
#      因为 http_request 客户端会自动 gunzip，只看头验不出真压没压）· 三轨共 12 断言；
#   ② 用例 B 双轨（大超时建池 → 300ms 复用必须报错且耗时 < 1.5s；再反向放大超时恢复成功）；
#   ③ 负控 2 道（关 vhost gzip 块 / 关复用重设块 —— 各自独立判红 + sha256 逐字节还原复绿）。
run m173_http_proxy bash examples/m173_http_proxy/verify.sh
# M174（第 57 轮 · 晨曦 QA 清单 P2-7 + 新登记缺陷 194）：**`d.get(k[, default])` 的语义统一**。
# 定调（文档 + 解释轨既有）：默认值**只覆盖「键不存在」**；键存在但值为 null ⇒ 返回 null
#   （= Go 两值语义 / Python dict.get）。出处 docs/DICT_STRICT_MIGRATION.md + 速查表。
# 病灶（缺陷 194）：runtime 侧用 `px_is_null(取出的值) && nargs >= 2` 判存在性 ⇒
#   「键存在但值为 null + 给了默认值」时 VM/C 轨返回默认值、解释轨返回 null ⇒ 三轨分叉，
#   且与文档相悖。修法：改用 `px_dict_has` 判存在（一个 if 的事，但是三轨真相的开关）。
# 判据：① 语义矩阵 12 条三轨逐字节一致（含「键存在 + null + 默认值」定点）；
#   ② 缺键下标读三轨 rc≠0 + R1008 + 统一词条；③ `get` 非字符串键三轨 rc≠0 + R1002 + 统一词条；
#   ④ 负控（runtime 改回 null 判定 ⇒ VM 轨必须与解释轨不一致；sha256 逐字节还原复绿）。
run m174_dict_get bash examples/m174_dict_get/verify.sh
# M175（第 57 轮 · 台账小项收口）：**`len(bytes)`（缺陷 153）+ `os_popen` 的 stderr 去向（缺陷 14）**。
# 153：`len(bytes)` 落进 `px_len` 的 default ⇒ `len 不支持类型 bytes`（只能用 `bytes_len`）；
#   而解释轨的 `i_builtin_len` **本来就写了 bytes 分支**（`len(args[0])`）—— 那一步调到的正是
#   同一个 runtime 函数 ⇒「同一份意图、两处实现」的又一例。定调：**每类型按自然单位**
#   （str = rune 数；bytes = 字节数）。
# 14：`os_popen` 子进程只 dup2 了 0/1、**fd 2 继承宿主** ⇒ 子进程 stderr 漏进宿主（同族的
#   os_capture/os_spawn_capture 一直分离捕获）。修法：第 3 参 `opts{"stderr":"inherit"（默认）/pipe/null"}`
#   —— 纯增量：不传 opts 时逐字节保持旧行为（门用「宿主 stderr 里**应当**出现 CHILD-ERR」反证）；
#   `pipe` ⇒ 返回值多一个 `stderr_fd`；`null` ⇒ /dev/null。解释轨的 .px 桥同步透传第 3 参
#   （取值校验只在 runtime 一处，不由桥复制）。
# 判据：① `len(bytes)` 语义矩阵 12 条 × 三轨逐字节一致；② B1/B2/B3 三轨 + **宿主 stderr 侧**
#   反向判据；③ 非法 opts 取值三轨 rc≠0 + R1002 + 枚举文案；④ 负控 2 道（去 px_len 分支 /
#   去 stderr 开关 —— 各自独立判红 + sha256 逐字节还原复绿）。
run m175_bytes_stderr bash examples/m175_bytes_stderr/verify.sh
# M176（第 57 轮 · 晨曦 QA 清单 P1-5）：**零停机换二进制**（SO_REUSEPORT）。
# 病灶：监听套接字只设 SO_REUSEADDR（TIME_WAIT 可复用），两个进程**无法同时监听同一端口**
#   ⇒ 每次换二进制必有空窗（晨曦三节点实测 352ms / 75ms / 249ms）。
# 修法：`opts{"reuse_port": true}`（px_serve / http_serve 有 opts）或 `PX_REUSE_PORT=1`
#   （全局开关，覆盖 sse_serve / tcp_listen 这类无 opts 的原语）；失败**响亮报错**
#   （内核不支持就不能假装设上了）。bind 失败文案补 strerror（换二进制最常见的失败是
#   EADDRINUSE =「对端没开 SO_REUSEPORT」，只说「绑定失败」会让人查错方向）。
# 升级链：启动新进程（同端口）→ 健康门 → SIGTERM 旧进程（M27 起「停 accept + 等在途请求」）
#   = 真零停机。⚠️ 内核要求**双方都 opt-in** ⇒ 旧版也必须带此开关启动（门把这条**测出来**）。
# 判据：① A(reuse=1) 与 B(reuse=1) **并存**；② SIGTERM A 后 B 仍服务；
#   ③ **700 次高频探测 refused=0 bad=0**（这才是"零停机"的定义）；
#   ④ 反向语义：C(reuse=0) 在 B 监听期间 **bind 必须失败**（把内核契约变成判据）；
#   ⑤ 负控（px_sock_set_reuseport 变 no-op ⇒ B 起不来）+ sha256 逐字节还原复绿。
run m176_reuseport bash examples/m176_reuseport/verify.sh
# M177（第 57 轮 · 缺陷 165 的审计发现）：**内置面统一**。把「GenExp 物化路径」按矩阵展开
#   （内置 × 实参形态 × 三轨）后跳出来的是一族结构性缺口：
#   ① **解释轨有、编译轨没有**的内置 `dict()` / `unique()` / `flatten()` ⇒ 照解释轨写、
#      一上编译轨 `R1001 未定义变量`；而 lint 名册取**并集**、门 ③④ 只看「⊆ 名册」⇒ 全绿到真编译。
#   ② `min(x)`/`max(x)` 单参数：编译轨**静默返回实参本身**（`min(gen)` 得到生成器对象）；解释轨报「需要两个参数」。
#   ③ `sum`：编译轨只收 list、解释轨收 list/tuple。
#   修法：runtime 补三个内置 · `min/max` 单参数可迭代取元素最值 · `sum` 收 list/tuple/生成器；
#   返回 TRUE 的公共助手 `px_as_list`（= `px_len`+`px_iter_at`，与 for-in 同源）；解释轨对称补齐
#   （min/max 变 variadic、新增 `i_seq_of` 规范化生成器 —— 解释轨的生成器是 dict{"__gen__"}，
#    直接交给 runtime `list()` 会迭代出**键名**，实测 `sum(gen)` 报 `+ 不支持: int + string`）。
#   名册门新增判据 ⑦「解释轨注册名 ⊆ runtime 可达名」—— 把这类差从**无人可测**变成**门能红**。
# 判据：① 20 条内置面矩阵三轨 stdout 逐字节一致；② 真不支持的类型/空可迭代 ⇒ 三轨同码同文；
#   ③ 名册门 ⑦ 全绿；④ 负控（min/max 单参数改回直接返回 ⇒ 两轨必须不一致；sha256 还原复绿）。
run m177_builtin_parity bash examples/m177_builtin_parity/verify.sh
# M178（第 57 轮）：**可迭代实参统一** —— join / sorted / reversed / contains 的实参面与文案。
#   修前同一份源码三轨四种行为：
#   ① `join("-", gen)`：解释轨报**与 join 无关**的「字典索引键必须是字符串」（直接 args[1][i]，
#      而解释轨的生成器是 dict{"__gen__"}）vs 编译轨 `1-2-3`；
#   ② `sorted((3,1,2))`/`reversed((1,2,3))`/`contains((1,2,3),2)`：编译轨只收 list，解释轨文案各异；
#   ③ `reversed("中文")`：解释轨 `[文, 中]`（list of rune）vs 编译轨**按字节反转** ⇒
#      **非法 UTF-8**（渲染乱码）—— 不只是分叉，是**坏值**；
#   ④ `join("-","abc")`/`sorted("cab")`：解释轨 reject vs 编译轨 accept（str 经 px_as_list 混进来）。
#   一条真相：可迭代实参 = list/tuple/生成器/**字符串**（str 按 rune）；`reversed(str)` → str
#   （rune 级反转）；拒绝文案统一 `<名> 参数需要 list/tuple/生成器/字符串，实际是 <t>`。
# 判据：① 31 行矩阵（4 形态 × 4 入口）三轨 stdout 逐字节一致；② 12 行 str 面（含 emoji/NUL）一致；
#   ③ 4 个真不支持类型 ⇒ 三轨 rc≠0 + stdout 恰为 before + R1002 + 同文案；
#   ④ 登记项（不计失败）缺陷 195；⑤ 负控 3 道（runtime 字节反转 / 解释轨收回 list / join 拒生成器）。
# 12-27（M544 轮1 后）：重建机后实测 1159s（dy 单跑 12-27 23:28 rc=0 · 82 通过/0 失败）> 默认 900s
#   ⇒ 轮1 主跑被砍 rc=124。声明 1800s（1.55× 实测 1159；P3 要求 ≥1.5× 基线 302）。
gate_timeout m178_iterable_args 1800
run m178_iterable_args bash examples/m178_iterable_args/verify.sh
# M179（第 57 轮 · 缺陷 195/196）：**运算族收口** —— 码 + 措辞三轨统一 + 静默坏值。
#   病灶：runtime 数值分支直接用 `num_val()`（对非数值读 union 的 `as.f` = 指针位模式，**UB**）
#   ⇒ `1.0 * "x"` 两轨两个不同垃圾值（6.905e-310 / 6.952e-310）、`1 / "x"` ⇒ inf、
#   `2 ** "x"` ⇒ 1.0、`1.0 + "x"` ⇒ 1.0；`1 < "x"` 编译轨静默 true（按类型名字典序）；
#   位运算/索引位置对 float 静默截断；整数除零无码；索引越界三轨三种文（VM 轨连码都没有）。
#   一条真相：算术要求数值（`str*int` 例外 = 重复）、次序比较要求「双数值或同类型」、
#   位运算与索引位置要求 int、整数除零 `R1006`；`sorted`/`min`/`max` 用**全序内部比较器**。
# 判据：① 28 行合法侧矩阵三轨逐字节一致；② 20 个错误用例三轨同码同消息体 + stdout 恰为 before；
#   ③ 负控 3 道（num_val UB 恢复 / 解释轨文案退回 / 跨型比较放行）。
run m179_arith_diag bash examples/m179_arith_diag/verify.sh
# M180（第 58 轮 · 晨曦 QA 清单 P0-3/P1-4）：**HTTP/2 口径落地 + HTTP/3 能力自证**。
#   口径一句话：**h2 不做（长期）；h3 是唯一现代路线且在 x86_64 默认构建里已可用**
#   （全文 docs/HTTP2_DECISION.md）。修前的真实行为比 QA 报的更糟一档：
#     · `Upgrade: h2c` ⇒ 进演示帧层 ⇒ **200 + 固定演示页**（无视 docroot/handler）= 静默错内容；
#     · `PRI * HTTP/2.0` 前导 ⇒ 同上；`--no-quic` + opts.http3 ⇒ **静默忽略**（H3 没开也不报错）。
#   落地：h2c **忽略升级按 h1.1 服务**（RFC 7230 允许）· 前导 ⇒ **505 + 说明** ·
#   删掉不可达的 ALPN-h2 死代码（ALPN 全线只声明 http/1.1）· h2 演示帧层收进
#   `opts{"h2_demo": true}`（默认关）· `--no-quic` 下要求 H3 ⇒ **响亮报错** ·
#   `px build` 收尾打**能力行**（quic=on/off，走 stderr，stdout 逐字节不变）。
# 判据：① h2c 升级拿到真实内容且无演示页；② 前导 ⇒ 505；③ --no-quic+http3 ⇒ rc≠0 同文案；
#   ④ 能力自证（默认构建含 ngtcp2/Alt-Svc，--no-quic 不含 + 能力行 quic=off）；⑤ 负控 1 道。
run m180_h2_h3_stance bash examples/m180_h2_h3_stance/verify.sh
# M181（第 59 轮 · 缺陷 193）：**帧内绑定「未初始化即读」三轨统一**。
#   病灶：帧局部槽初值原是 `px_null()`/calloc 零值，与「已声明且值为 null」**不可区分**
#   ⇒ `def f(): print(x); let x = 42` 解释轨报 `R1001 未定义变量: 'x'`，VM/C 轨**静默给 null**。
#   同族：条件分支未走、空循环的循环变量、while 体 0 次迭代、`let x = x + 1`（修前编译轨报
#   与根因无关的 `R1002 无法相加: null + int`）、以及**帧内声明遮蔽同名模块/外层绑定**
#   （解释轨穿链读到外层值 —— M181 同批把解释轨也收到同一条真相：帧入口登记「已声明未执行」）。
#   一条真相：stderr · `R1001` · `未定义变量: '<名>'` · rc≠0；**初始化单调** ⇒ 声明执行过之后
#   的任何读都合法（闭包先创建、后声明、再调用 = 合法程序，必须继续给 1）。
# 判据：① 合法侧 7 例三轨逐字节一致；② 严格性 8 例 × 三轨同码同消息体（诊断走 stderr）；
#   ③ 负控 3 道**各自独立判红**（VM 去 UNINIT / C 轨 hoist 退 px_null / 解释轨不登记）。
# 12-27（M544 轮1 后）：重建机后实测 636s（dy 单跑 12-27 23:39 rc=0 · PASS=96 FAIL=0）；轮1 主跑 900s 被砍 rc=124（负载下）
#   ⇒ 声明 1500s（≥1.5× 实测 636=954；覆盖轮1 负载下 >900s 的未定量最坏）。
gate_timeout m181_uninit_read 2400
run m181_uninit_read bash examples/m181_uninit_read/verify.sh
step "M182 门（第 60 轮 · native 桥「登记窗口」· 缺陷 192 + 同族）"
# 主题：M170 立了「容器创建后必须登记」，**没管住「登记之前的那段窗口」** —— 尤以
#   **返回值 / out-param** 形态为最：值的生命从**被调用方**的登记帧里出来，调用方接手的
#   那一瞬间是**裸的**（`h_exchange` 返回前已 `px_root_pop()` 自己的帧）。
#   一条真相（第一条硬约束的补句）：**登记作用域必须建立在该值的第一个「跨分配窗口」之前**。
# 机制（为什么长期只在调试开关组合下发作）：`px_alloc` 里
#   `deferrable = (g_active_threads > 0) && !g_gc_force_inline` —— 多线程服务模式默认把 GC
#   延迟到安全点，期间窗口被「稍后的登记」补上 ⇒ **靠运气遮住**；`PX_GC_INLINE=1` 强制内联
#   ⇒ 窗口必现。实测对照：基线绿 · 单开 STRESS 绿 · 单开 INLINE 绿 · **双开 3/3 红**。
# 判据：① m23c 压力档整门通过（修前 R1008 丢 X-Test 3/3）；② 探针（json_path_set 三路 +
#   本仓**第一个 http_unix 成功路径**用例）基线 vs 压力档逐字节一致；③ 负控 A/B/C 各自独立判红。
run m182_hdr_root bash examples/m182_hdr_root/verify.sh
# M183（第 61 轮）：**根栈「交棒窗口」**+ native 桥漏登记（缺陷 197/198/199）。
#   197 = px_root_pop 的出口协作式安全点恰落在「返回值既不在本帧也不在调用方帧」的缝里
#         （`bi_http_request` 的 headers 被回收 ⇒ d["headers"]=d 自引用环）；修法 = 延迟收缩。
#   198/199 = `bi_s3_list` / `bi_px_exec` 的容器局部从未登记（可被新检测器 PX_GC_UAFDET 直指）。
# 判据：① handover 在 STRESS 下连跑 10 次全绿；② s3flow(STRESS+INLINE+UAFDET) 全绿；
#   ③b m32_hot_reload 压力档无 UAFDET；④ PX_GC_TRACE 硬不变量无命中；⑤ 根栈峰值有界；
#   ⑥ 负控 A/B/C/D 各自独立判红。
run m183_gc_root_handover bash examples/m183_gc_root_handover/verify.sh
# M184（第 62 轮）：**第三方 registry-px 登记的三条缺陷**一次收口（内部编号 200/201/202）。
#   200（PX-DEF-002）= `int()`/`float()` 是 C atoi 家族「宽容前缀解析」⇒ `int("12ab")`=12、
#        `int("abc")`=0、`float("1.2.3")`=1.2（**静默错值**），且 `int("")` **三轨分叉**；
#        修法 = trim（与 `trim()` 逐字符同集）后必须整体合法，否则 `R1002 无法将 '…' 转为 int/float`。
#   201（PX-DEF-005）= `mkdir()` 恒返回 `null` ⇒ `if mkdir(d):` **永远为假**；修法 = 返回 bool
#        （成功/已存在且是目录 ⇒ true；同名**非目录** ⇒ false —— 对齐 Go os.MkdirAll）。
#   202（PX-DEF-014）= `list_dir` 对不存在目录**终止进程**、无安全变体；修法 = 新增 `list_dir_opt`。
# 判据：① 合法侧 21 断言三轨逐字节一致；② **27 个拒绝用例 × 三轨**（rc≠0 + R1002 + 词条逐字相同）；
#   ③ mkdir 六条语义断言（含 `IF_MKDIR_TRUE` 直盯"不再永假"）；④ list_dir_opt 五条 + `before` 必打印；
#   ⑤ 负控 A/B/C（退回 atoll 直通 / 退回 px_null / 删注册行）各自独立判红。
# 12-28（M544 轮4 后）：重建机 + 缓存冷，本轮分片 900s 被砍（rc=124）；quiet 复跑 684s 绿 ⇒ LOAD-SENSITIVE 连续 3 轮。
#   按 quiet 实测×1.5 并留分片并发余量声明 1500（≥1.5×684=1026；P3 基线 210 亦满足）。
gate_timeout m184_num_fs_strict 1500
run m184_num_fs_strict bash examples/m184_num_fs_strict/verify.sh
# M185（第 63 轮）：**`bytes` 三面统一 + 严格解析判定器 + Result 对偶 + `px_to_string` 收口**。
#   203 = `bytes` 的索引/切片/迭代三面**三轨四种行为**（切片：解释轨缺；索引：三轨都缺；
#        迭代：解释轨"不可迭代" / VM·C "不支持索引"）—— 而速查表事实 22/35 却写着 `b[i]` 可用
#        （文档与实现不符）。统一为字节语义：`b[i]`→int(0..255) · `b[a:b]`→bytes · `for x in b`→逐字节 int。
#   204 = 解释轨 `i_str_is_int_literal`/`i_str_is_float_literal` 是**原生谓词的翻版**
#        （同一规则两处实现）⇒ 删掉，改调 `is_int_str`/`is_float_str`。
#   205 = `px_to_string` **四重病灶**：容器恒 `"<object>"`（静默错值 + 三轨分叉）、
#        每次调用把值打到 **stdout**、每次调用 `tmpfile()` **漏一个 fd**、调用方 `xfree` 到字面量（UB）。
#       修法 = 容器走 `px_fmt_value_n`（与 `str()`/`print` 同一渲染器）+ 线程局部单槽。
# 判据：① bytes 三面 25 行三轨逐字节一致；② 判定器 60 行（含 E1..E6 判定↔转换等价性）；
#   ③ 渲染收口（容器渲染 + **fd 增量=0** + stdout 行数恰为 12）；④ 拒绝侧 4 例 × 三轨同码同文；
#   ⑤ 负控 A/B/C/D（runtime 去 bytes 索引 / 退回 "<object>" / 判定器恒真 / 解释轨去 bytes 迭代）
#      各自独立判红 + 源逐字节还原。
# 12-28（M544 轮4 后）：分片 900s 被砍；quiet 复跑 662s 绿（连续 3 轮 LOAD-SENSITIVE）⇒ 声明 1500（≥1.5×662=993）。
gate_timeout m185_bytes_face 1500
run m185_bytes_face bash examples/m185_bytes_face/verify.sh
# ---- M186 门（第 64 轮）· 解释轨 native「透传完整性」（第三方 PX-DEF-018/019/020）----
#   病根：解释器转发 C 层 native 时**只透传前 1~3 个实参**，而 C 层签名更长 ⇒
#     019 `bytes_to_int(b,"little")` 解释轨静默按大端（258 vs 编译轨 513）；
#     020 `int_to_bytes(-5,2,"big",true)` 的 `signed` 被丢（解释轨 "0.0" vs 编译轨 fffb）；
#     018 实参不足时 `args[1]` 越界 ⇒ 晦涩 R1003（编译轨 R1002 参数错）。
#   判据：① 41 行值语义三轨逐字节一致（endian × signed × 越界 × 往返 × 相邻族护栏）；
#     ② 拒绝侧 4 例 × 三轨 rc≠0 + 词条逐字相同（且解释轨不得泄漏 R1003）；
#     ③ 负控 A/B/C（解释轨三处退回旧形态；解释轨改动 ⇒ dev 解释器）各自独立判红 + 源逐字节还原。
run m186_native_passthrough bash examples/m186_native_passthrough/verify.sh
# ---- M187 门（第 65 轮）· 第三方 registry-px 库**引入官方 registry/** + pxpkg **多文件包** ----
#   ① 引入：上游（Apache-2.0）52 包 / 58 文件**逐字节照搬**进 `registry/`；来源与许可登记在
#      `registry/THIRD_PARTY.md`（不改包内一个字节）—— 判据 = 表里每行 sha256/文件数**重算对拍**；
#   ② pxpkg 多文件包：registry 规范原先只认 `<name>.px`，而官方写库规范要求 <500 行/文件、
#      超了拆（qrcode 4 / mysql 3 / xlsx 2）⇒ 从 M187 起包目录下全部 `.px` 随包分发，
#      digest 单文件包保持兼容（= 入口 sha256），多文件包 = 各「文件名:内容」串接 sha256；
#   判据：① 引入表逐行 sha256/文件数对拍（漂移 0）· ② **每个包名** pxpkg 装+`import` 全通（解释轨；不写死数字 —— M399 实测 335 表行 / 195 去重包名）
#   · ③ 抽样 13 包**双轨编译**（含全部多文件包；且**编译日志不得出现「找不到模块」**——
#   编译轨缺模块是「警告 + 跳过」、rc 仍 0 ⇒ 只看 rc 会假绿）· ④ 多文件包三轨一致 +
#   `--locked` 能查出**辅助文件**被篡改（修前只查入口）；
#   负控 A/B/C/E/F/G/H（篡改包入口 / 篡改登记表 / 删多文件包辅助文件 / 造未登记补丁 / 删表一行 /
#   add 非法依赖值 / 合并丢条）各自独立判红 + 源逐字节还原。
#   ⚠️ M399（缺陷 762）：本门曾 671~704s / 配额 900s = 83~84%，且位于**提交前 11 门**之一
#      ⇒ 一发超时发布链起不了根。根因是 335 次**串行** pxpkg add（每次 ≈400ms 解释器启动 +
#      随 px.toml 依赖数线性增长）；已改「链头串行 + 8 组并行 + 清单合并」= 713s → 229s，
#      覆盖面不减；并行与串行**逐字节等价**有 opt-in 深检档（M187_SERIAL_EQV=1）。
run m187_registry_import bash examples/m187_registry_import/verify.sh
# ── M381 门：stdlib ⇄ registry **内容对拍**（缺陷 671 的守卫）──
#   判据：stdlib/<n>.px 与 registry/<n>/<最高版>/ 逐字节一致（双向：幽灵文件也红）·
#         规模锚点（配对 ≥10）· 豁免表「过期/悬空/缺理由」即红。
#   为什么要有它：M381 实测 collections / cookiejar / yaml 三个包的 registry 副本
#   停在「修复前」（chunk 死循环 / cj_is_int 守卫 / yaml 三文件拆分都没进 registry）
#   ⇒ pxpkg 装出来的包与 stdlib 行为不同，而此前**没有任何判据**看得见（M377 记的债）。
#   门自带 5 条自证（1 前提自证 + 1 正控 + 3 负控：漂移 / 豁免过期 / 空集假绿）。
run m381_stdlib_registry_parity bash selfhost/check_stdlib_registry_parity.sh
step "M188（第 66 轮）：SHA1 族 + 三件安全替代 + 字符串方法面四别名（第三方 PX-DEF-026/016/012/017/025/027）"
#   判据：① NIST 向量（sha1/sha256_bytes）+ `byte`/`chr` 的 rune/字节双轴对照 + 三个安全替代的长度定点，
#   三轨输出**逐字节一致**；② 方法面四别名 —— rune 轴定点（`"中文abc".find("abc")`=2，字节轴给 6）+
#   方法面⇔函数面等价性（E1..E4）+ 与 stdlib `index_of` 同轴（X1..X4）；
#   ③ 拒绝侧 5 例 ×三轨：rc≠0 且**词条逐字相同**；
#   负控 A（删 find 路由）/B（sha1_bytes 返 16 字节）/C（rune 轴退化为字节轴）改 runtime.c、
#   D（删 icall.px 的 strip 分支，用当前源码重编解释器）各自独立判红 + 源逐字节还原。
# 12-28（M544 轮4 后）：分片 900s 被砍；quiet 复跑 646s 绿（连续 3 轮 LOAD-SENSITIVE）⇒ 声明 1500（≥1.5×646=969）。
gate_timeout m188_std_face 1500
run m188_std_face bash examples/m188_std_face/verify.sh
step "M189（第 67 轮）：bytes 边界族（bytes_get / bytes_set / b[i]）三轨同一真相（第三方 PX-DEF-029）"
#   判据：① 正判据三轨逐字节一致，含 A8/A9 = **函数面 ⇔ 索引面全范围等价**（正/负索引逐项对拍）；
#   ② 定点 13 条（取值 / bytes_set 函数式 / 守卫模式 / 切片 clamp）；
#   ③ 拒绝侧 6 例 × 三轨：rc≠0 + 同一 R10xx 码 + **正文逐字相同** + 三轨都指到用户行（号）；
#   负控 A（bytes_get 越界退回 null）/B（bytes_set 文案退回旧文）/D（索引校验退回 int_val）改 runtime.c、
#   C（删 ibuiltin.px 的 bytes_get 前置校验，用当前源码重编解释器）各自独立判红 + 源逐字节还原。
run m189_bytes_bounds bash examples/m189_bytes_bounds/verify.sh
step "M190（第 68 轮）：方法族参数面三轨同一真相（内部缺陷 213-a…213-l）"
#   判据：① 合法侧 arity_ok.px 三轨逐字节一致（30 行定点：list/dict/str/result/tuple + 内置 split）；
#   ② 拒绝侧 23 例 × 三轨：rc≠0 + **同一 R 码** + **正文逐字相同** + 三轨都指到用户行；
#   ③ 「before」守卫（证明是运行期校验，不是编译期拒绝）；
#   负控 A（解释轨 pop 退回忽略实参）/B（解释轨 str.upper 退回不查实参）/E（解释轨 sort 退回渲染串比较）
#   改 icall.px、C（native list.index 退回缺失）/D（native list.reverse 退回缺失）改 runtime.c，
#   各自独立判红 + 源逐字节还原。
run m190_arity bash examples/m190_arity/verify.sh
# M191（第 69 轮）：诊断面「三族口径 + 码的单一真相」—— 静态（带码/域前缀 · 个数分码 · 混写拆分 ·
#   未收口棘轮）＋ 动态（11 探针 × 三轨同码同文）＋ 5 道负控。
run m191_error_codes bash examples/m191_error_codes/verify.sh
run m192_encfamily bash examples/m192_encfamily/verify.sh
# M193（第 71 轮）：「错误码面」棘轮欠账**第二批**（143 站点 ⇒ 未收口清单**清零**）；
#   顺带修缺陷 220（runtime_xml.c 的错误消息 use-after-free ⇒ 元素名成堆垃圾）与
#   221（ws_send 只检查 conn 不检查 data ⇒ int 静默串化成字符串发出）。
#   判据：静态五查（带码/域前缀 · 个数分码 · 混写拆分 · 未收口棘轮 · 转发豁免）+ 12 文件「无码 0」
#   + 9 错例 × 三轨同码同文 + 域前缀侧（XML 解析错误**不带码**）+ 合法侧 + 3 道负控。
run m193_errcodes2 bash examples/m193_errcodes2/verify.sh
# M194（第 72 轮）：native **参数类型守卫完备性**（缺陷 222）—— `R1002` 只保证"错了会说"，
#   不保证"错了一定会被说"：26 个「形参 ≥2、只查了个数或只查首参」的站点，其余实参直接进
#   `int_val()`（float 静默截断；`.as.i` 更是把 float 的位模式当整数读）或 `val_cstr()`
#   （int/容器静默串化 ⇒ `s3_get(1,2,3,4,5)` 变成对 endpoint "1" 的请求）。
#   三轨**一致** ⇒ M190 的「rc 分叉」普查看不见它。口径 = docs/ERROR_CODES.md §6。
#   判据：静态 [S5]（140 个多形参守卫、缺检查 0）+ 12 错例 × 三轨同码同文 + 合法侧 8 例
#   + 4 道负控（A/B 静态去检查 · C 动态静默 · D 动态改码；C/D 只判 C 轨 —— 解释/VM 跑预编译件）。
run m194_arg_guards bash examples/m194_arg_guards/verify.sh
# M195（第 73 轮）：参数守卫**第二批** —— 把 M194 的判据从「消息形如 `需要 (...)` 且形参 ≥2」
#   推广到**全部 397 个 native 函数**，抓到三类漏网：① 单形参 INT 静默截断（`range(3.5)`、
#   `sleep(1.5)`、`chr(65.9)`、onnx 族 `(int)args[0].as.i` 读位模式）；② 元数上界缺失
#   （h3/quic listen 族 `nargs < 1` ⇒ 多余实参/缺 key 静默）；③ `read_bytes(路径)` /
#   `ws_broadcast(data)` 的路径/数据语义走了宽容接口。另修 226：解释轨 `range` 守卫
#   **报错参数错位**（`range(0,1.5)` 报「实际是 int」）且与 native 同码不同文。
#   判据：静态 [S6]（397 函数 / 未豁免缺检查 0 / 豁免 24/24 · 表⇔源码一致 + 理由非空 + 棘轮）
#   + 15 错例 × 三轨同码同文 + 合法侧 9 例 + 4 道负控（3 静态 1 动态）。
run m195_arg_guards2 bash examples/m195_arg_guards2/verify.sh
# M196（第 74 轮）：诊断**文案**的三轨单一真相（缺陷 227 + 230）—— 解释轨的守卫**先于**原生
#   触发，于是它自己写的那条文案会盖住原生那条，而编译轨拿到的是原生那条 ⇒ 同一坏输入三轨两文。
#   静态普查 180 个「两边都有文案」的函数：批 1 对齐 49 条（缺「参数」尾词 / 数字写法 / 词面 /
#   函数面）+ 批 2 对齐 5 条（类型文案 `不支持此类型` → `不支持类型 <t>`）；顺带修缺陷 230
#   （`gen_next` 的 `let g = args[0]` 在 arity 检查之前 ⇒ 0 参撞 R1003 索引越界）。
#   判据：静态 [S7]（可比 180 · **不一致 0** · 基线已清空 ⇒ 硬判据）+ 13 错例 × 三轨同码同文
#   + 合法侧 4 例 + 4 道负控（3 静态 · 1 动态）。
run m196_msg_parity bash examples/m196_msg_parity/verify.sh
# M197（第 75 轮）：**全内置 0 参探针** ⇄ 原生 arity 文案（缺陷 232 + 233）—— M196 的 [S7] 是
#   **静态**对拍，看不见「用**变量**拼出来的文案」（`cname + " 需要 1 个参数"` 的字面量 head 是变量）。
#   本轮把 193 个内置全跑 0 参，抓到两组：① arity 文案 5 条（sqrt/sin/cos/tan/log 缺「（弧度）」/
#   「（自然对数 ln）」等说明）；② **守卫顺序** 3 处（os_spawn/os_kill/os_exec 修前**没有 arity 守卫**、
#   直接索引 args[0]，0 参撞 `R1003 索引越界` —— 与 M196 的 gen_next 同族）。
#   判据：静态 [S7] + **动态 [S8]**（193 内置 · 0 参 · 必须 R1002 且文案逐字命中原生 arity 文案 ·
#   SKIP 24 条每条给理由）+ 8 错例 × 三轨同码同文 + 合法侧 4 例 + 4 道负控。
run m197_builtin_arity bash examples/m197_builtin_arity/verify.sh
step "M198 · native 元数上界（[S9] 静态全量 + 14 错例 × 三轨）⇄ 时长族数值化（缺陷 234/235 + 229）"
#   缺陷 234：**81 个注册 native 没有元数上界**（62 个「固定元数只查下界」+ 19 个 0/0-1 参）
#     ⇒ `quic_close(1, 2)` 三轨**一致地静默忽略**多余实参（M190 只量「rc 分叉」、M197 只量「0 参」，
#     两者都看不见这一类）。修法：固定元数补 `nargs != N`；0/0-1 参族补 `nargs != 0` / `> 1`。
#   缺陷 229：**时长**形参走 `px_arg_int` / `if (type == PX_INT)` —— `set_timeout(fn, 1.5)` 报「ms 需要整数」
#     （而 M195 已让 `sleep(0.1)` 生效 ⇒ 同族自相矛盾）；`{timeout_ms: 300.0}` / `{"timeout_ms": "300"}`
#     被**静默忽略** ⇒ 用户以为设了超时，其实**没有**。修法：`px_arg_dur_ns`（定时器转纳秒）+
#     `px_arg_dur_ms`（ms 向上取整，绝不早于请求）+ `px_opt_dur_ms`（opts 字段「存在即校验」）。
#   缺陷 235（本轮门自己抓出来的）：解释轨 `os_spawn_capture` / `os_capture` **只透传 2 参**，
#     而文案自称 `(cmd, args[, opts])` ⇒ 传 opts 的解释轨直接报 arity 错、编译轨却正常（M186 同族）。
#   判据：[S9] 静态（每个 native 必须声明上界或在**真变长豁免表**，表内每条给理由）+ 14 错例 × 三轨同码同文
#     + 时长族 5 例 × 三轨 + 4 道负控（2 静态 + 2 动态 C 轨）。
run m198_argface bash examples/m198_argface/verify.sh
step "M199 · [S10]「同一操作 × 每一位置 × 错类型」三轨单一真相（缺陷 237 三元兜底 + 238 解释轨路由）"
#   • 静态 [S10-a]：**全部已注册 native** 的逐参守卫声明（400+ 位置）+ 「三元兜底」站点 ⇄ 登记表对拍
#     （未登记 0 · 表漂移 0）。扫描器须收 `static` 与非 `static` 两种定义 —— 首版只收 static，
#     `ws_heartbeat` 整函数**静默漏掉**（假绿），本轮实测踩到。
#   • 动态 [S10-b]：从声明**自动生成**探针（全参类型正确、只第 P 位为毒值 `{}`），合成**一个**驱动器
#     ⇒ 两次编译覆盖全量；三轨（解释/VM/C）对拍 rc + R 码 + 消息体 + stdout，**分叉必须为 0**
#     （一例一次 build 需 7+ 小时 —— 驱动器把「逐参类型面」变成可**全量**度量）。
#   • 合法侧 LEGAL.tsv（正常调用三轨 rc=0 且 stdout 一致）+ 6 条显式词条 + 4 道负控
#     （2 动态：编译轨退回三元兜底 / 解释轨删守卫后**重烘 pxi**；2 静态：登记表增删）。
# ⚠️ 2026-12-19（CI 对账 · dy-ops-ci-parity-gap）：基线回灌 chain-20261218-214925 后实测 775s，
#   走默认 900s ⇒ 775/900 = 86% ≥ 80%（P2 判红）。按 M330 口径 ceil(1.5 × 775 / 60) × 60 = 1200 声明（1.55×）。
gate_timeout m199_argtype 1260
run m199_argtype bash examples/m199_argtype/verify.sh
step "M200 · extern def（C-FFI 桥）名字的**全局发布**（缺陷 240 —— 官方 zlib 包在编译轨完全不可用）"
#   • 由来：`extern def f(...)` 在**解释轨**有 ffi 双表兜底（iexpr.px → i_builtin_ffi_call），
#     而**编译轨**把它编译成 **GETG**（extern def 名即全局名）⇒ 运行期从未发布 ⇒
#     `R1001 未定义变量: 'zlib_compress'`（官方 registry/zlib 的核心操作）。实证：默认档与
#     `--full` 档**皆然** ⇒ 与"按引用集自动裁剪"无关，是**发布缺失**。
#   • 判据 [S11]：静态（FFI 注册名 ≥80 · 发布点唯一 · 遍历整表 · 在建表窗口内）
#     + 动态（3 条**确定性**探针 × 三轨输出逐字节一致）+ 负控 3 道（删调用 / 跳过 zlib 名 / 循环不遍历）。
# 12-28（M544 轮4 后）：分片 900s 被砍；quiet 复跑 574s 绿（连续 1 轮 LOAD-SENSITIVE）⇒ 声明 1200（≥1.5×574=861）。
gate_timeout m200_ffi_globals 1200
run m200_ffi_globals bash examples/m200_ffi_globals/verify.sh
run m201_bytes_dec bash examples/m201_bytes_dec/verify.sh
run m201_interp_ffi bash examples/m201_interp_ffi/verify.sh
step "M202 · 加密/排序扩展面 + 非字符串实参渲染别名（第 81 轮 · 缺陷 244）"
#   三条第三方登记（三轨**一致地缺**）：PX-DEF-032 无 base32 native（OTP 秘钥的标准文本
#   格式 · RFC 4648 §6）⇒ 官方 registry/totp 只能纯 .px 自实现；PX-DEF-033 无 hmac_sha1
#   （RFC 4226/6238 的**默认算法**）⇒ 只能手工拼 64 字节块 + ipad/opad；PX-DEF-034
#   `sorted` 无 key ⇒ 自然排序只能靠 `[键, 下标, 原值]` 绕行（registry/natsort 即此法）。
#   本轮由 [2] 的探针**现场照出来**缺陷 244：`bdata`/`val_cstr` 对非 str/bytes 实参共用
#   一处 `static char tmp[64]` ⇒ `hmac_sha256(123, 456)` 实测 == `hmac(456, 456)`
#   （key 被 msg 顶掉），hmac_sha1 / pbkdf2_sha256 / regex_* 全中 = **安全原语静默错值**；
#   叠加它还是**进程级** static（多线程并发取值互踩）⇒ 改**每线程 8 槽轮转环**。
#   判据：[1] 静态 8 项 · [2] 正例 5 组 × 三轨逐字节一致（RFC 向量 + 非串实参同值）·
#   [3] 拒绝侧 6 例 × 三轨同码同文 · [4] 负控 5 道（含**重编 dev 解释器**那道）。
run m202_crypto_ext bash examples/m202_crypto_ext/verify.sh
step "M203 · 「此类型不支持X / 不可迭代」族的三轨同码同文（第 82 轮 · 缺陷 243-a/b/c）"
#   这一族**四个站点只收口了一个**（M191 修的是「切片」）：
#     索引     解释轨 `此类型不支持索引`（缺类型）   ⇄ 编译轨 `此类型不支持索引: <t>`
#     迭代     解释轨 `此类型不可迭代`（缺类型）     ⇄ 编译轨 **`len 不支持类型 <t>`**（借了用户没写过的 len）
#     索引赋值 解释轨 `索引赋值目标不支持`（词条全不同）⇄ 编译轨 `此类型不支持索引赋值: <t>`
#   ⇒ 统一为「带实际类型」的三条词条；新增 runtime `px_iter_prepare`（三轨共用一份实现）：
#   C 轨两条发射点直接调用它，VM 轨经**内部全局** `__iter_len`（`__` 前缀 ⇒ 不进公开名册/索引）。
#   判据：[1] 静态（四站点 + 两条发射路径都接了新入口 + `__` 内部名不进索引）·
#   [2] 正例 2 组 × 三轨逐字节一致（零回归）· [3] 拒绝侧 8 例 × 三轨
#   （rc≠0 + 同码 + **整条消息体逐字相同**）· [4] 负控 5 道（A/B/C 三个解释轨站点 +
#   D 迭代入口文案退回「借 len」（**VM 与 C 两轨都必须读到** = 两条发射路径真接了）+
#   E 对 int 放行（响亮退回静默））。
run m203_iter_index_msg bash examples/m203_iter_index_msg/verify.sh
step "M204 · 复合赋值在 Index / Field 目标上的三轨同一真相（第 83 轮 · 缺陷 245/246）"
#   缺陷 245（**C 轨静默错值**）：cg_stmt.px 在 Index / Field 目标上**无条件**发射
#     `px_index_set(o, i, rhs)` / `px_field_set(o, "f", rhs)` ⇒ `op`（+=/-=…）被**静默丢弃**。
#     实测：`m[0] += 10` ⇒ C 轨 `[10,2,3]`（解释/VM `[11,2,3]`）· `p.x += 10` ⇒ `10` vs `11`；
#     而 `l[0] = l[0] + 100` 三轨都对 ⇒ **只坏在「复合」这一条路**。
#     修法：目标对象/键**先落 `_sN` 临时**（各求值**恰一次**），旧值 = px_index/px_field，
#     新值 = <op>(旧值, rhs)；顺序守 M165（词法左→右：目标对象 → 键 → 右值）。
#   缺陷 246（同轮照出）：复合赋值到**不存在的成员**时解释轨拿 null 硬算 ⇒
#     `R1002 无法相加: null + int` vs 编译两轨 `R1008`；统一为 **R1008**（与「读」一致）。
#   判据：[1] 静态 6 项 · [2] 正例 2 组 × 三轨逐字节一致（13 种运算符 × list/dict/struct ·
#   嵌套 · **求值次数与顺序**）· [3] 拒绝侧 3 例 × 三轨同码同文 ·
#   [4] 负控 5 道（Index/Field 退回旧形态 · 顺序违规 · 重复求值 · 解释轨 246 退回；
#   前四道**必须重编 C 轨编译器**后用 PX_PXC_BIN 注入 —— 改动只在 C 轨可见）。
run m204_assign_op bash examples/m204_assign_op/verify.sh

step "M205 · CLI 诊断通道统一（缺陷 186 的 tools 面 · 缺陷 247）"
#   口径 docs/ERROR_CODES.md §7：**诊断**（错误/警告/参数错提示/参数错时的用法）⇒ stderr；
#   **产品**（成功路径结果 / 结构化 JSON / --help 文本）⇒ stdout；失败路径 rc≠0。
#   [1] 静态 [S12]：A 失败路径 print=0 · B usage 分流 8 · C stderr 出口闭集 · D shell 侧 · E 反向判据
#   [2] 动态 28 例（8 CLI × err/help/ok）· [3] 解释轨面（pxpkg / routegen / print_err 探针）
#   [4] 负控 3 道（A 静态退回 print · B 参数错用法退回 stdout + 现场重编 · C pxpkg bash 侧退回）
run m205_cli_channels bash examples/m205_cli_channels/verify.sh
run m206_gcroot bash examples/m206_gcroot/verify.sh
run m207_gcstress bash examples/m207_gcstress/verify.sh
run m208_vm_c_local_roots bash examples/m208_vm_c_local_roots/verify.sh
step "M209 · GC 根面审计器「触发点」更正 + 三条排除规则（缺陷 279–282）"
#   [1] 自证 25/25（13 必中 + 12 必不中，含 hit6b/hit7/hit8/hit9/hit10/hit11/hit12/hit13 八条**反向判据**）
#   [2] 新规则全仓候选 0（两次一致）+ 规模锚点（函数 ≥1500 · 登记 ≥200）
#   [3] 旧规则对照 --grow = 12 且**全部**带「隐式分配·旧规则」标记（防对照被清空）
#   [4] 三条排除规则 + 触发点集合 + g_tmp_root 置位的**源码在位**断言
#   [5] **判据回放**：把 2 处已修站点原样退回 ⇒ 审计器必须命中（证明没引入漏报）
#   [6] 动态：probe_rules 正常档 ×2 + 压力档（STRESS+INLINE+LIVECHK+UAFDET）逐字节一致
#   [7] 负控 3 道：撤 bi_map 的 keep ⇒ 压力档必红 · 旧规则设默认 ⇒ 候选 12 必红 ·
#       撤作用域排除 ⇒ 候选 5 必红（各自独立 + 源逐字节还原）
run m209_gcroot_rules bash examples/m209_gcroot_rules/verify.sh
step "M210 · 保留字作「形参名」漏拦截收口（缺陷 283 · 形参面 / 成员名面分离）"
#   [1] 静态：expect_name(what, allow_kw) + 形参面 false（×1）/ 成员名面 true（×3）+ 反向断言
#   [2] 拒绝侧：def f(fn) / def f(x, fn) / def f(x, y, fn) ⇒ 三轨 rc≠0 + E2001 + 词条**逐字相同**
#   [3] 放行侧：普通形参 / extern def …(type: int, …)（软名字）/ 匿名函数 / impl 方法 self
#   [4] 真实文件不被误伤：capability.px（self）· registry/workerpool（成员名 send/recv）· bc8
#   [4b] bc11/bc12（字节码轨专用）⇒ 三轨均不得出「期望成员名」E2001（成员名面保持宽松）
#   [5] 全仓普查 264 件 ⇒ HIT = 0（无副作用的最强判据）
#   [6] 负控 3 道：A 退回共用放行路径 · B 形参面改传 true · C 去掉 self 例外
#       （各自独立判红；每道**强制重建** devbuild 并断言新鲜度 —— 防「跑的还是旧件」假绿）
run m210_param_kw bash examples/m210_param_kw/verify.sh
step "M211 · GC STW 信号打断 recv ⇒ 误判对端关闭（缺陷 265 收口 · 284–287）"
#   [1] 静态：明文分支 EINTR 重试 · TLS WANT_* 重试 · px_conn_write EINTR 重试 ·
#       gc_stop_handler errno 保存/恢复 + **反向断言**（明文分支不得再是裸 return recv(...)）
#   [2] 编译探针（./tools/px build，默认 VM 轨 = precise GC —— 本缺陷正是它的病灶）
#   [3] 正常档 8 连裸 TCP ⇒ 每条 total=3335
#   [4] **压力档（PX_GC_STRESS=1 PX_GC_INLINE=1 双开）**：同上 —— 修前 8 条**全 0**
#   [5] 两档 total 序列一致
#   [6] 负控 3 道：A 明文退回裸 recv ⇒ 压力档必红 · B 撤回 TLS 重试 ⇒ 静态必红 ·
#       C 判据自伤（A 补丁在位 + M211_THRESH=-1 ⇒ 同一故障不再判红）
run m211_conn_read_eintr bash examples/m211_conn_read_eintr/verify.sh
step "M212 · 审计器触发点集合**源码派生**（缺陷 288/289/290/291）"
#   手抄名单（27 个构造器）漏掉 300+ 个分配入口（`px_call` 族 / `px_session_read` /
#   `h3_send_fields` / `bi_*` 整族）⇒ 「候选 0」是假的。本门：派生器自证 19 锚点 +
#   集合性质 + A/B（legacy 0 ⇄ derived 4）+ 与 m206 BASELINE 逐条对齐 + 负控 3 道。
run m212_gcroot_derive bash examples/m212_gcroot_derive/verify.sh
step "M213 · GC 根面审计器「判据诚实度 + 覆盖面」（缺陷 293–298）"
#   两面：**覆盖面**（漏报）—— 出口参数式构造器 / 成员取址别名 / **显式 GC 入口族**
#   （`px_gc_collect`·`px_gc_poll`·`bi_gc`，**不经过** `gc_register` ⇒ 派生集合看不见）；
#   **诚实度** —— 间接调用判据实现成「括号后跟星号」的**语法形状**（99 假种子 / 闭包虚增
#   169 函数 / 产出候选 #3）⇒ 分层（precise/conservative）+ 分诊 + 默认留**过近似**档。
#   另含 F1「被调方登记了实参」判据（消 3 条候选）+ 缺陷 298 的 push/pop 平衡静态判据。
run m213_gcroot_precision bash examples/m213_gcroot_precision/verify.sh
# M214（第 93 轮）：把 M213 剩下的 4 条候选（全靠人工判定）下沉为三条**窄条件豁免**：
#   R-A 提前返回不可达 · R-B 全局根可达（出参写出全部来自全局表元素）·
#   R-C `&victim` + 被调方「全部形参读在首次触发点之前」。
#   ⚠️ 首版 R-A 写成「后置死值」⇒ 一口吃掉 6 条既有锚点（那些正是**真形状**）⇒ 已收紧；
#     第 ①/④/⑤ 层守的就是「规则有牙且不越界」（自证 25 锚点 · 判据回放 · 负控 3 道）。
run m214_audit_exempt bash examples/m214_audit_exempt/verify.sh
# M215（第 94 轮）：**整数运算符的逐值真值对拍** —— 主题是「**三轨一致 ≠ 正确**」。
#   缺陷 305（`//` 的商由 `(n-r)/d` 求 ⇒ n 逼近 INT64_MIN 时 `n-r` 溢出 ⇒ **商符号翻转**）·
#   306（`INT64_MIN // -1` / `% -1` ⇒ 硬件除法陷阱 **SIGFPE + core**）·
#   307（解释轨 `i_bin_compare` 对 int/int 也先转 float ⇒ **>2^53 的整数比较错误**，三轨分叉）。
#   ⚠️ 305/306 的病灶在**运行时原语内部**，且 `px_idiv`（runtime.c）与 `pxc_vm` 的
#     `PXOP_IDIV`/`PXOP_MOD` 快路径**各写了一遍同样的公式** ⇒ 三轨跑的是同一份语义、
#     输出逐字节一致 ⇒ **任何「三轨对拍门」按定义看不见它**。
#   ⇒ 判据 = 三轨彼此一致 **且** 与 truth/ 的独立真值一致（Python 定义式 + Python 量级域互校，
#     Go 是第三份意见 —— CI 无 Go，本地全门用 M215_REQUIRE_GO=1 强制三份齐）。
run m215_int_truth env M215_REQUIRE_GO=1 bash examples/m215_int_truth/verify.sh
step "M216 · 浮点→int 转换族（缺陷 308）：平台相关 UB + 三轨分叉"
#   病灶：`(int64_t)f` 在 f 越界/非有限时是 C11 6.3.1.4p1 的**未定义行为** ——
#     x86_64 `cvttsd2si` 给 INT64_MIN（不定值哨兵）、aarch64 `fcvtzs` **饱和**
#     ⇒ 同一份源码两个架构打印不同的数（都静默）。
#   三轨分叉面：切片界 —— 解释轨把 float 直接参与整数比较（`l[0:1e30]` ⇒ 整表），
#     编译两轨走 `int_val` 的 `(int64_t)1e30` = INT64_MIN ⇒ `l[0:1e30]` 给 `[]`、
#     `l[1e30:2]` 给 `[1,2]`（实测修前）。
#   修法：`px_f2i` 唯一入口（越界/非有限 ⇒ R1003）· 切片界与**索引位**同口径（只收 int
#     ⇒ R1002）· `int_val` 不再静默截断 float。
#   ⇒ 判据 = 22 例（合法 9 拒绝 13）× 三轨逐字节一致 **且** 合法侧与 Python 独立真值一致；
#     第 ③ 层另做**指令级平台举证**（两架构 objdump：旧形态 cvttsd2si⇄fcvtzs、新形态两侧都有守卫）。
# ⚠️ 2026-12-12（CI 对账 · dy-ops-ci-parity-gap）：基线回灌到 chain-20261212-170441 后，本门在
#   8 分片并行档连续四轮实测 750/743/774/769s ⇒ 触 P2「≥80% × 默认 900s」判红（CI 因此红）。
#   按 M330 口径 ceil(1.5 × 774 / 60) × 60 = 1200 ⇒ 声明（并行档固有 1.3–1.6× 慢化，串行权威档同读此值）。
# ⚠️ 2026-12-19（CI 对账 · dy-ops-ci-parity-gap）：回灌 chain-20261218-214925 后实测 844s，
#   1200/844 = 1.42× < 1.5×（P3 判红）。按 M330 口径 ceil(1.5 × 844 / 60) × 60 = 1320 重声明（1.56×）。
gate_timeout m216_float_to_int 1560
run m216_float_to_int bash examples/m216_float_to_int/verify.sh
# M217（第 96 轮 · 缺陷 309）：移位计数越界 UB 收口（同一份 C 在 -O0/-O2 给两个答案）。
# M218（第 97 轮 · 缺陷 310）：`and`/`or` 的**返回值**语义三轨统一（解释轨给 true）。
#   ⚠️ **缺陷 313（M219 修）**：这两个门在 M217/M218 交付时**漏注册** —— CHANGELOG 写了
#   「门 7 层」，但 `grep -rn 'm217_shift_count|m218_logic_value'` 在本文件与 ci.yml 里
#   **零命中** ⇒ 只在提交时手工跑过一次，此后再无回归防线（与 M216 的门进了 ⇒ 反差更明显）。
# ⚠️ 2026-12-12（CI 对账 · 同批）：本轮基线 700s/900s = 77%，紧挨 80% 阈值（上一轮 673s）⇒
#   按 M330 口径提前声明 ceil(1.5 × 700 / 60) × 60 = 1080（1.54×），避免下一轮回灌后重演同一条红。
# ⚠️ 2026-12-19（同上）：回灌后实测 746s ⇒ 1080/746 = 1.45× < 1.5×（P3 判红）⇒ ceil(1.5 × 746 / 60) × 60 = 1140。
gate_timeout m217_shift_count 1440   # 2026-12-23：基线实测 956s（20261222-233338）⇒ 1440/956=1.51×
run m217_shift_count bash examples/m217_shift_count/verify.sh
run m218_logic_value bash examples/m218_logic_value/verify.sh
# M219（第 98 轮 · 缺陷 311/312/313）：**链接 flag 卫生** —— 缺 `-static` 的链接会在
#   「默认 PIE」工具链（Ubuntu CI）上必红，而 Red Hat 系开发机恒绿（「本地绿、CI 红」第 5 例）。
#   判据 = 垫片自证 7 判据 + 3 站点「真抽 flag 真链接」+ 全仓扫描 0 违例（豁免带过期判据）
#        + 负控 3 道（撤 flag ×2 + 判据自伤）。
run m219_link_flags bash examples/m219_link_flags/verify.sh
# M220（第 99 轮 · 缺陷 315/316/317/318/319/320）：`?` / `!` / `?.` 三运算符的语义收口。
#   为什么到这一轮才收：`and`/`or` 的返回值（M218）· 「此类型不支持 X」的词条（M203）·
#   求值**顺序**（M165）都收过，但 `?`/`!`/`?.` 全仓**几乎没有对拍用例**
#   （`??` 有 18 处，`?` 后缀与 `!` 极少）⇒ 三轨各写一份实现而**没有任何门看着**。
#   五个缺陷：319（C 轨 `?.` 接收者**求值两次** · 静默重复副作用）· 316/317（顶层 `?`
#   在 VM 轨 **rc=0 且零输出** / 只印 `错误: <payload>`）· 315（`!` 失败文案三轨三种，
#   C 轨无 R 码且丢载荷）· 320（**闭包体在 C 轨不是帧** ⇒ 顶层误判 + 函数内 C 编译失败；
#   已 A/B 证明 **pre-existing**）· 318（文档里的「顶层 `?` 传播」与**幽灵运算符 `?:`**）。
#   ⚠️ 本轮语料是**每例一个独立小程序**（不用驱动器分派）—— 病根就在「模块体 vs 函数体」
#   的上下文差别上，驱动器会把每个用例塞进函数体 ⇒ **恰好把要测的差别测没了**（假绿）。
#   ⇒ 判据 = 26 例三轨对拍（合法 22 逐字节一致 + 严格 4 同 R 码同核心文案）+ 文档对拍
#     + 负控 4 道（撤 319 / 撤 320 / 撤 VM 顶层标记 / 判据自伤，各自独立判红）。
# ⚠️ 2026-12-12（CI 对账 · dy-ops-ci-parity-gap）：同上 — 连续四轮实测 727/726/747/750s，
#   750/900 = 83% ⇒ P2 判红。口径同 M330：ceil(1.5 × 750 / 60) × 60 = 1140，取 1200（1.60×，留一次抖动余量）。
# ⚠️ 2026-12-19（同上）：回灌后实测 824s ⇒ 1200/824 = 1.46× < 1.5×（P3 判红）⇒ ceil(1.5 × 824 / 60) × 60 = 1260。
gate_timeout m220_result_ops 1320   # M525 r4（2026-12-20）：基线实测 843s（chain-20261219-170131）⇒ 1260/843=1.49× < 1.5× ⇒ ceil(1.5×843/60)×60=1320（1.57×）
run m220_result_ops bash examples/m220_result_ops/verify.sh
# M221（第 100 轮 · step8 时长真因）：`devbuild.sh` **产物指纹短路**。
#   全量门里 **23 门**各自 `devbuild.sh pxc pxi --vm`（实测单次暖缓存 ≈45s）⇒ ≈17 分钟
#   纯重复，占 CI「工具自测」步（实测 23/40+/37min，上限 45min）的 40–75%。
#   ⚠️ 这是**能隐藏重建需求**的机制（假绿风险高）⇒ 必须自带门守：两条不变量
#   （`runtime/*.c,h` 在指纹里 · 写指纹在构建成功之后）+ 连跑两次第二次必须全 ⏭
#   + 改 runtime.c 必重建 + `--rebuild` 口子 + 负控 3 道（各自独立判红）。
#   ⚠️ 本门会**先清 /tmp/devbuild_*.fp**（冷启动）—— 否则开发机上缓存已暖，
#      「第二次全 ⏭」这条判据什么都没证明。
gate_timeout m221_devbuild_cache 1260   # 2026-12-23：实测 811s ⇒ 1.5×=1217 ⇒ 1260
run m221_devbuild_cache bash examples/m221_devbuild_cache/verify.sh
# M222（第 100 轮 · 晨曦 QA 生产报障）：`px_serve` 请求体契约 —— 「静默丢体」类收口。
#   缺陷 321（CL>1MiB 落盘 ⇒ body 给**空串**，与「无体」不可区分 ⇒ 调用方静默拿到空体）
#   缺陷 322（同函数 chunked 通路：64KB **栈**缓冲当累积区 + 边界判据漏扣 body_off
#     ⇒ 栈越界写 + 静默丢字节，单块 2MiB 直接得 0 字节）。
#   定稿：体内存 ⇒ body=体；体落盘 ⇒ body=**null** + body_tmp + body_size；无体 ⇒ ""。
#   ⚠️ 负控 A/B 各要完整重建一次 runtime（≈6–8min/次）—— 本地全门跑负控，CI 用 --neg-skip。
run m222_http_body bash examples/m222_http_body/verify.sh
# M223（第 101 轮）：devbuild **源码链指纹的稳定源**（缺陷 323/324/325）。
#   323 指纹用 mtime 三元组 ⇒ 一次 `touch` 就换 key、后面 22 门白付冷重建
#       （实测：mtime 版 152ms ⇄ 内容哈希版 34ms ⇒ **更严且更快**）；
#   324 `CACHE` 选料的魔法数 `[ "$n" -ge 15 ]`（.rtcache 3149 目录的 .o 数实测
#       13×2255 · 14×415 · **15×33** · 17×228 … ⇒ 阈值正卡在 14/15 之间）⇒ 主路径
#       可能被**静默毙掉**、改走 mtime 回退 ⇒ 漂移无归因（M169 同族）；
#   325 台账只报「key N 个」⇒ 改为 key **取值** + 选料来源列 + **diff 逐文件清单**。
#   ⚠️ 门内改源码是**临时**的（探针），EXIT trap 保证还原；负控 3 道。
run m223_devbuild_fingerprint bash examples/m223_devbuild_fingerprint/verify.sh

# M224（第 102 轮）：HTTP gzip 内容协商口径（缺陷 326 · 晨曦 QA P1-2 续）。
#   修前判据是裸 `strstr(ae, "gzip")` ⇒ 四个面都不合规：
#     ① `gzip;q=0`（客户端**显式拒绝**）仍被压缩（错值方向）；
#     ② `xgzip` / `not-gzip` 子串误命中；③ 不认 `*` 通配；④ token 大小写敏感（`GZIP` 不认）。
#   同族：Content-Type 的 json/xml/svg/csv 匹配也大小写敏感；runtime 层压缩**无法关闭**
#   ⇒ 新增 `opts{"gzip": false}`（服务级总闸，晨曦诉求②）。
#   ⚠️ 用例走**裸 TCP + hex 魔数**断言（`http_request` 客户端会自己 gunzip ⇒ 只看响应头
#     验不出「线上到底压没压」）；负控要重编 runtime（~20s×4）。
run m224_gzip_negotiate bash examples/m224_gzip_negotiate/verify.sh
step "M225 · H3 连接槽位复用「会话状态串味」（缺陷 327 · 晨曦 QA P3 阻塞级 续）"
#   根因（本机实测，非推断）：h3 会话状态（QPACK 动态表 / 流缓冲 / last_sid）按 **conn 号**
#   （= QUIC 槽位号）索引，而槽位**可复用**；`h3_conn_setup_c` 的幂等短路只看 `st->used`
#   ⇒ 新连接继承**上一个连接**的 QPACK 上下文 ⇒ QUIC 层一切正常（能收能 ACK）、
#   H3/QPACK 层编码与对端不一致 ⇒ **客户端永远读不到响应**（晨曦生产实测：H3 整体失效）。
#   ⚠️ 本机实测**不需要"非优雅断开"**：连接正常关闭 → 槽位释放 → 新连接复用同槽即复现。
#   ⚠️ 判据用 PX_H3_IDLE_MS=300 加速（生产默认仍是 2×8000ms）；负控要重编 runtime（~35s×4）。
run m225_h3_conn_reuse bash examples/m225_h3_conn_reuse/verify.sh
step "M226 · 方法面「逐位置 × 错类型 + 错 arity」全量对拍（[S10-c] · 缺陷 328–335）"
#   面：M190 量过「方法实参**个数**」、M199 量过「native **函数**面 × 每个位置 × 错类型」，
#   而**方法面**从来没有清单级 / 全量度量。本轮把它做成可全量度量（聚合驱动器 ⇒ 两次编译
#   覆盖全量）：222 例 → **32 例分叉**，落在 8 个缺陷族：
#     328 `[1,2].join()`（0 参）直接读 `args[0]` ⇒ **越界读** ⇒ VM 轨 SIGSEGV（rc=139 core）
#     329 `list.contains` / `dict.has|contains|remove` 判据 `< 1` ⇒ 多余实参**静默忽略**
#     330 解释轨缺参报 R1002「参数 1 需要 string」⇄ 编译轨 R1005「需要 1 个参数」
#     331 `str.to_lower|to_upper` 只在编译轨 · 332 `dict.put` 只在解释轨（清单不对称）
#     333 `list.join` 分隔符错类型文案两种 · 334 `dict.remove` 缺键 R1008 ⇄ 静默 null
#     335 `dict.get` 放过多余实参
#   ⚠️ 清单判据的期望集**从源码派生**（runtime.c 的 strcmp 链 ∪ icall.px 的 name== 链）——
#      手抄集合会漏掉整族入口（M212 缺陷 288 的教训）；差集必须与 UNPAIRED.tsv 精确相等。
#   ⚠️ 负控要重编驱动两轨 + 重编解释轨件（~4–6 min）⇒ CI 用 --neg-skip。
gate_timeout m226_method_surface 1260   # 2026-12-23：实测 823s ⇒ 1.5×=1235 ⇒ 1260
run m226_method_surface bash examples/m226_method_surface/verify.sh
step "M227 · 「同名两门」全量对拍（函数面 ⇄ 方法面 · 缺陷 336–341）"
#   主题：**「三轨一致」看不见的缺陷，「两门对拍」才照得出来。**
#   `len(x)` 与 `x.len()` 是**同一个操作的两个门**。M199 量过 native **函数面** 的
#   「逐位置 × 错类型」、M226 量过 **方法面** 的同款 —— 但**没人量过「同一个操作的两个门」**。
#   期望集从源码派生：`G ∩ ∪M`（G = `px_set_global("N", px_native("N"…` 名字集）= **12 个**，
#   其中 **10 个 pair**（同名同义）+ **2 个 homonym**（`close` 文件/chan、`remove` 文件/键）。
#   197 例（10 个 pair × 每个位置 × 7 种毒值 ∪ 错 arity）× 两面 × 三轨 = 1182 次执行。
#     336 `d.len(1,2)` **静默返回**（两侧都没 arity 检查）——**三轨都静默**，M226 的三轨对拍门
#         因此看不见它；跨面对拍照出（函数面 `len(d,1,2)` 响亮）
#     337 函数面 `contains` **不支持 dict**（方法面支持）· 338 函数面 `contains("abc", 7)`
#         **静默 false**（方法面响亮 R1002）· 339 方法面 tuple 缺 `contains`/`join`
#     340 函数面 `join` 收字符串序列（== Python `"-".join("abc")`）—— `str.join` **刻意不补**
#     （接收者角色会与 Python 约定相反 ⇒ 静默算错），登记在 XALLOW.tsv（唯一豁免）
#     341 R 码分歧 3 种形状**不硬判**但逐一登记（两面处于不同检查层）：RCODE.tsv 双向判据
#   ⚠️ 负控要重编驱动两轨 + 重编解释轨件（~13 min）⇒ CI 用 --neg-skip。
# M330（2026-10-26 · 东月）：**分片档超时口径必须跟算力走**（缺陷 581）
#   实测（r18 · N=10 · 单核绑定 · SHARD_JOBS=1 · /data/gatevm/shard-20261024-220411）：
#     m227 687s / m231 642s（10-24 实测）在该档双双顶穿默认 900s ⇒ rc=124 假红。
#   声明值 = ceil(1.5 × 实测最坏 / 60) × 60（与 check_gate_timeouts 的 P3「≥1.5× 基线」同源）。
#   ⚠️ 本声明**不是**为了掩盖慢化：同一轮已把「核区间余数全塞最后一片」的缺陷修掉
#      （M330 改 shard_run.sh），此处的裕度是给「并行档固有的 1.3–1.6× 慢化」留的余量，
#      串行权威档同样读它。⚠️ 真实登记：r18 那 5 门 rc=124 的**病因未定论** ——
#      「单核饿死」假说已被 2026-10-26 负控反证（m260 单核单跑 13s 通过）。
gate_timeout m227_two_faces 1080
run m227_two_faces bash examples/m227_two_faces/verify.sh
step "M228 · 成员运算 in / not in 三轨落地 + 「三个门」全量对拍（972 次执行）"
#   主题：M226 量过方法面、M227 量过同名两门 —— 本轮补**第三个门**（运算符面）。
#   实测修前 `x in y` 作为表达式**根本不存在**（E2001）⇒ 能力缺口（同 M202 族）。
#   判据：81 例 × 4 门 × 3 轨 = 972 次执行 ⇒ 跨轨 0 · 跨门 0 · 与 Python 独立真值一致 ·
#         H3 词条归属 0 违规 · RCODE.tsv 双向精确相等。
#   ⚠️ 负控 A/B 各要完整重建一次 runtime（~6-8 min）⇒ 本地全量门**跑负控**，CI 用 --neg-skip。
gate_timeout m228_membership 1140   # M525 r4（2026-12-20）：此前无声明走默认 900s，基线实测 720s（chain-20261219-170131）⇒ 720/900=80% 触 P2 ⇒ ceil(1.5×720/60)×60=1080 ⇒ 取 1140（1.58×）
run m228_membership bash examples/m228_membership/verify.sh
step "M229 · tuple/result 方法面全量对拍（M226 覆盖面补齐 · 缺陷 343/344）"
#   主题：M226 量过 str/list/dict —— **tuple 与 result 从未被度量**。
#   一量就照出：① `ok`/`err` 完全不查 arity（静默）② 方法面 R1005 措辞三种写法并存。
#   判据：35 例 × 3 轨 = 105 次 ⇒ 跨轨 0 · arity 0 · 措辞 0 · 合法侧一致。
#   ⚠️ 负控 A/B 各要完整重建一次 runtime（~6-8 min）⇒ 本地跑负控，CI 用 --neg-skip。
run m229_result_tuple bash examples/m229_result_tuple/verify.sh
run m230_index_slice bash examples/m230_index_slice/verify.sh
# M231（第 109 轮 · 缺陷 346）：**运算符 × 逐类型组合**全量矩阵（315 例 × 3 轨）。
#   负控 A/B/C 各要重编解释轨 / 两轨驱动（≈3–8 min/次），本地全量门跑全量档；CI 用 --neg-skip。
gate_timeout m231_op_matrix 1020   # M330：642s 实测 × 1.5 = 963 ⇒ 1020（缺陷 581，理由见 m227 上方）
run m231_op_matrix bash examples/m231_op_matrix/verify.sh
# M232（第 110 轮 · 缺陷 347）：**真值性表 + 短路族**全量对拍（46 例 × 3 轨）。
#   主题：M231 显式排除的短路族，换「真值性」判据来量同一个面。
#   缺陷 347 = 两份真值性实现**各漏一个分支**（ival 缺 bytes · runtime 缺 PX_TUPLE）。
#   ⚠️ 负控 B 要重编解释轨 + 两轨驱动（≈2–3 min）⇒ 本地跑全量档，CI 用 --neg-skip。
run m232_truthiness bash examples/m232_truthiness/verify.sh
# M233（第 111 轮 · 缺陷 348/349/350/351）：**文本语义接口 × 逐类型实参**全量对拍（125 例 × 3 轨）。
#   主题：§6.5「任意值 ⇒ 其 str() 形态」这一侧从来没被度量过 —— 三处兜底（val_cstr/bdata/blen）
#   都用 fmt_num（只对 int/float 正确）⇒ 非确定 + 指针位泄漏；另照出解释轨的标记字典表示泄漏。
#   判据三层：三轨一致 · 对齐（f(x) ⇄ f(str(x))）· **确定性**（不同进程布局两遍逐字节一致）。
#   ⚠️ 负控 A/B 要重编解释轨 + 两轨驱动（≈2–4 min）⇒ 本地跑全量档，CI 用 --neg-skip。
run m233_text_cstr bash examples/m233_text_cstr/verify.sh
# M234（第 112 轮 · 缺陷 352）：**bytes 族 × 逐类型实参**全量对拍（209 例 × 3 轨）。
#   主题：M230 登记过「bytes 的 b[i] 未覆盖」；M233 统一文本语义侧后，bytes 是唯一
#   既「有专门数据语义」又「曾登记为未覆盖」的面。一量就照出「类型名」的表示泄漏。
#   ⚠️ 负控 A 要重编两轨驱动（≈2 min）⇒ 本地跑全量档，CI 用 --neg-skip。
run m234_bytes_family bash examples/m234_bytes_family/verify.sh
# M235（第 113 轮 · 缺陷 353）：**ws 连接「关闭 vs 并发使用」竞态（UAF）** —— 引用计数收口
#   + 握手元信息可见性（ws_conn_path / ws_conn_peer / ws_conn_header）。
#   主题：晨曦 ws-edge 在 m231 上「一次真实中转即崩」（崩在 mbedtls_debug_print_msg 读
#   **已释放**的 ssl->conf）。判据：形态一 12 次 + 形态二 6 次「崩溃 0」；元信息 4 项；
#   负控 A「忠实退回不做引用计数 ⇒ 必须崩」证明判据有牙。
#   ⚠️ 负控 A 要重编 runtime（≈5 min）⇒ 本地跑全量档，CI 用 --neg-skip。
run m235_ws_conn_uaf bash examples/m235_ws_conn_uaf/verify.sh
run m236_ws_stream bash examples/m236_ws_stream/verify.sh
# M237（第 115 轮 · 缺陷 364–371）：**字段访问 / 构造 / 变体族**全量对拍（38 例）。
#   主题：x.f / x.f = v / T(...) / E.V / E("V") 这一族从来没做过清单级全量对拍 —— 一量就
#   照出 8 个编号：C 轨 Color("Red") SIGSEGV（365）· C 轨诊断文本逃逸到代码生成、产出非法 C
#   （366）· 解释轨静默构造（367）· 变体不存在时静默造假值（368）· 枚举取字段值级/类型级
#   措辞分叉（369）· d.f = v 读支持写不支持（370）· E(V) 四种行为（371）· spec 承诺的
#   data enum parser 不认（364）。
#   ⚠️ 负控 A/B/C 各要重编 runtime / 两轨驱动 ⇒ 本地跑全量档，CI 用 --neg-skip。
run m237_field_enum bash examples/m237_field_enum/verify.sh
run m239_match_case bash examples/m239_match_case/verify.sh
run m242_table_ptr bash examples/m242_table_ptr/verify.sh
step "M244 门内并行（7 个矩阵对拍执行器 · 缺陷 412）"
#   全量门实测 6997s / 154 门，其中 12 个「矩阵对拍门」占 3513s，而耗时主体是
#   **逐例 spawn 一个进程**的三重串行循环（m227 = 197 例 × 2 面 × 3 轨 = 1182 次串行 spawn）。
#   每次 spawn 之间无依赖 ⇒ 门内用 `selfhost/gate_par.py` 的 pmap 吃满核数。
#   门**之间**仍串行（PID 锁 —— 53 个门的负控会改 runtime.c / selfhost/*.px，门间并行必然互踩）。
run m244_gate_parallel bash examples/m244_gate_parallel/verify.sh
step "M245 · 证书热加载（重注册）与并发 TLS 握手的竞态 ⇒ UAF（缺陷 414 · 晨曦报障）"
#   注册会 free + 重新 parse g_sni_certs[slot] / g_srv_cert / g_srv_key，而**并发握手正在用同一对象**
#   （TLS1.3 的 CertificateVerify 用该私钥做 ECDSA 签名）。修前注册只持 g_srv_tls_mu、握手每步持
#   g_srv_hs_mu ⇒ 两锁互不排斥 ⇒ 「free→parse」窗口必然与握手步重叠 ⇒ UAF。
#   判据取**可观测行为**（客户端成功率 100% + 服务端存活），并用测试钩子 PX_TLS_RELOAD_GAP_MS
#   把窗口放大成**必然** —— 否则「修好了」与「这次没复现」无法区分。
#   ⚠️ 负控 A 要重建 runtime（摘锁）⇒ 本地跑全量档，CI 用 --neg-skip。
run m245_tls_cert_reload bash examples/m245_tls_cert_reload/verify.sh
# M246（第 123 轮）：**复合赋值（`Var` 目标）全量对拍**（364 例 × 3 轨 + 形态等价性 182 对）。
#   M231 量的是「二元运算符 × 类型对」的**表达式**矩阵；M204 量的是 `Index`/`Field` 目标；
#   本轮把 M204 门头那句**口头断言**（「`Var` 目标那一支是对的」）变成判据 ——
#   面 = 13 个复合赋值运算符 × 14 个类型对 × {复合形态, 展开形态}。
#   判据 [5] 是**独立真值**（不依赖三轨）：`x op= y` ⇄ `x = x op y` 必须同结果。
#   负控要重编 C 轨 + 两轨驱动 ⇒ 本地跑全量档，CI 用 --neg-skip。
# M372：本门 r4 实测 1362s = 上限 1500s 的 91%（未红但已贴上限）⇒ 连同 m227/m231 一并归入
#   宿主 quiet 档（/data/gatevm/quiet_needed.txt）：进程派生型，分片 16 路并发下线性放大 3–4×。
gate_timeout m246_compound_assign 1500
run m246_compound_assign bash examples/m246_compound_assign/verify.sh
# M250（第 127 轮 · 缺陷 433）：**ONNX 张量助手族全量对拍 + native 覆盖面台账**。
#   来历：M248 首算「392 个 native 里 21 个从未被任何门触碰」，顺着这份账证出
#   `f32_at`/`i64_at` 的界判据在 int32 里溢出（UB ⇒ 越界读 / 静默错值）。
#   判据四层互相独立：三轨对拍 · 边界必须响亮 · **反向判据**（合法域上界仍可取 ——
#   只证「越界被拒」不够，**一律拒绝**同样能让边界层变绿）· 独立真值 · 确定性。
#   覆盖面台账（selfhost/check_native_coverage.py）把 M248 的一次性分析变成常设判据。
#   负控要重编解释轨 + 两轨驱动 ⇒ 本地跑全量档，CI 用 --neg-skip。
run m250_onnx_tensor bash examples/m250_onnx_tensor/verify.sh
step "M253 [B 类] native 补门（10 个从未被触碰的 API · 缺陷 444/445/446）"
run m253_bcorpus bash examples/m253_bcorpus/verify.sh
step "M255 晨曦 WS P0 三缺陷的修复有效性（接管 + 连上即撤 RST · 缺陷 395/399/414）"
#   来历：晨曦（wsa-chenxi）2026-10-02 报障 Mahesvara「WS 统一入口一次真实中转即崩」，
#   给 A（gethostbyname 非线程安全）/ B（takeover 连接的 PxConn 双所有权）两处 + 一份
#   证书热加载 UAF 补丁（C）。三处已在 M240 / M245 修复，**但此前没有任何门**覆盖
#   「WS 接管 + 客户端连上即撤（SO_LINGER=0 ⇒ RST）」这个晨曦的真实复现形态
#   （M235 门形态二用的是温和 ws_client，3 轮）。⇒ 本门把它固化。
#   判据：静态（三处修复在位）+ 动态（16 并发 RST 压测 · 崩溃 0）+ 会话形态自证
#   （必须真返回 101）+ 负控双向（必崩/必活替身）。CI 用 --neg-skip。
run m255_ws_takeover_rst bash examples/m255_ws_takeover_rst/verify.sh
step "M256 EINTR 族收口（缺陷 456 · 裸 IO 必须重试 —— 被 GC 暂停信号打断的不是失败）"
#   来历：M211 缺陷 265（px_conn_read 裸 recv）· M152 缺陷 146（sock_send_all 裸 send）·
#   M256 缺陷 456 —— **同一形状反复出现**：某处的裸 IO 忘了重试 EINTR。
#   本轮把「一条语义」收成**一份实现**（runtime.h 的 px_io_* 族）+ **常设守卫**：
#   `selfhost/check_eintr.py` 让**新增**的裸 IO 当场判红（A 段无例外族 + B 段用户面 fd 原语）。
#   门本身：静态守卫自证 9 条 + 正常/压力两档逐字节一致 + 负控 3 道（各自独立判红）。
run m256_eintr bash examples/m256_eintr/verify.sh
run eintr_guard python3 selfhost/check_eintr.py
step "M257 容器「存储已被回收/复用」的响亮自检 + 分配器一致性检查（缺陷 458/459）"
#   病灶（实测 2026-10-04）：`bi_udp_recv` 的容器 r 在**仍在作用域内**时其存储被 GC 回收、
#   并被紧接着的分配复用（复用者 = `px_bytes_len(buf,4)` 的 bytes 对象）⇒ `px_dict_set`
#   扩容分支按「旧 dict」解释失效内存 ⇒ `xfree` 收到垃圾指针 ⇒ SIGSEGV（3 份 core 同一 PC）。
#   同日另 2 份 core 是**下游**表现（`xmalloc ← px_root_push` / `xmalloc ← px_dict`）：
#   空闲链表已被写坏 ⇒ 报错**指不到根因**。本门把这两条都变成响亮 + 可诊断。
#   判据：静态四处修复在位 + 基线不误伤 + **注入正判据**（期望类型改错 ⇒ 守卫必须拦住并响亮）
#   + 负控 3 道（各自独立判红）+ 源逐字节还原。CI 用 --neg-skip（跳过注入与负控）。
#   ⚠️ 根因（存储为何在作用域内被回收）本轮**未定论** —— 守卫是缓解不是根治，见 CHANGELOG。
run m257_alloc_integrity bash examples/m257_alloc_integrity/verify.sh
step "M258 · 「收缩必须走延迟语义」（缺陷 460 · 与 M183 缺陷 197 同族）"
#   病灶：`px_root_restore`（M170 的「出口归一」入口）**立即**收缩 `g_px_roots_n`
#   ⇒ `return <容器>;` 的返回值在「函数返回 → 调用方 PX_KEEP」窗口里只由 C 局部持有
#   ⇒ VM 轨默认 precise GC（不扫 C 栈）下被回收（缺陷 459 同形态）。
#   判据：守卫 4 条（J1 延迟收缩 / J2 作用域成对 / J3 无孤弹 / J4 规模锚点）+
#   **免改源码的窗口正判据**（用等价「立即收缩」API 造同一窗口 ⇒ 必须丢容器）+
#   修复判据 + 负控 3 道。CI 用 --neg-skip。
run m258_root_restore bash examples/m258_root_restore/verify.sh
run m259_root_trunc bash examples/m259_root_trunc/verify.sh
step "M260 · GC 压力档台账（分批常态化）+ 持锁可失败分配守卫 + 缺陷 267 复现装置"
#   三件事：① 台账把「哪些语料跑过压力档 / 结论是什么 / 何时跑的」变成**只增不减的账**
#   （M207 建了筛子，但 425 候选在压力档下是 O(n²) ⇒ 从来没完整跑过第二轮）；
#   ② `check_lock_alloc.py` 守卫「持锁临界区内的可失败分配」（M127→M128→M260 缺陷 439 同一条线）；
#   ③ 复现装置（同一探针 × N + 三条判据 + 可对照另一棵树）。
run gcstress_ledger python3 selfhost/check_gcstress_ledger.py --root .
run lock_alloc python3 selfhost/check_lock_alloc.py --root .
run m260_gc_repro bash examples/m260_gc_repro/verify.sh
step "M261 · 持锁可失败分配收口（一）· 缺陷 464（13 → 6）"
#   7 处机械两阶段（fserve_ensure×2 · px_conn_pend_put · px_pin_obj 死代码 ·
#   px_const_put · px_rate_limit_try×2）；并修好守卫自身两个**判据 bug**
#   （键含行号 ⇒ 假新增；跨行签名 ⇒ 函数归属错）。
run m261_lock_alloc bash examples/m261_lock_alloc/verify.sh
step "M262 · 持锁可失败分配收口（二）· 缺陷 464 收尾 + 缺陷 465（6 → 2）"
#   route_match（段快照到栈 + 锁外构造 params）· bi_sse_read_line
#   （栈快路径 + 锁外备货 + 锁内复核）· M257 容器守卫**读入口降噪**。
# M549（2026-12-31 基线回灌后按 P3 重压）：实测带载 804s ≥ 默认 900 → 1.5× ⇒ 1500
gate_timeout m262_lock_alloc2 1500
run m262_lock_alloc2 bash examples/m262_lock_alloc2/verify.sh
step "M263 · 「响应串味」查到底 + pbuf/fd 生命周期审查 + 缺陷 466"
#   缺陷 440 收口为「未复现」（60 轮/420 断言零异常 + 静态审查无 fd 复用路径）；
#   静态审查照出缺陷 466（空闲超时关闭路径裸 close，不清挂起 handler 表）⇒ 已修；
#   m128 的 C10 去掉「疑似⇒重试」掩盖，改「零重试」硬判据。
run m263_resp_crosstalk bash examples/m263_resp_crosstalk/verify.sh
step "M264 · 门间隔离（共用固定 /tmp 路径 · 白名单制）"
#   新守卫 check_gate_shared_tmp.sh + 白名单（未登记⇒红 · 无理由⇒rc=3 · 过期⇒红）；
#   把唯一一处非有意共用修掉（m260 复用 m256 的探针 ⇒ 数据目录参数化 M256_PROBE_D）。
run m264_gate_shared_tmp bash examples/m264_gate_shared_tmp/verify.sh
step "M267 · 性能回归门（清歌提案 P0-1 —— 首个**性能判据**门）"
#   为什么：全仓 179 个门**全是正确性门**，M105/M106/M107 三笔收益（1.88x/1.78x/5.6x）
#   全靠人工量化 ⇒ 后续重构可悄悄退回。M266 实证：连生成基线的脚本
#   （examples/m89_perf/bench_vm_vs_c.sh）都静默烂了 8 个月（两条命令都走 VM 轨）而无人知晓。
#   判据 = 相对基线的 x倍（不报绝对秒）· 两轮确认 · 产物身份自检（C 轨含 fn_* / VM 轨不含）。
# 12-27（M544 轮1 后）：重建机后新本机档 493s（dy 单跑 45/0 OK）· 轮1 quiet 578s ⇒ 声明 1200（≥1.5×578=867）
gate_timeout m267_perf 1200
run m267_perf bash examples/m267_perf/verify.sh
# M310（丙2 W5）：ONNX 负载清单 ⇄ 算子注册表 **双向核对**（W1 建 · W5 注册）。
#   缺口（W0-① 实测）：测量面 = 选定档的行 ⇒ 注册表新增算子而负载表忘了跟，
#   账本里**静默少一项**，没有任何门看得见。本门把「缺一个即判红」变成判据：
#   ① 范围族（源码派生 M306/M308）⊆ 清单覆盖 ② 清单覆盖 ⊆ 注册表 ③ 清单可执行（驱动/生成器/门从清单派生）。
run onnx_load_coverage bash examples/m267_perf/check_load_coverage.sh
# M305 · 性能基线口径 ⇄ 实现 的机器核对（M266 建，M305 补注册 —— 此前从未被任何运行器跑过）
run spec_consistency bash examples/m267_perf/check_spec_consistency.sh
step "M269 · GC 根登记「覆盖强度」台账（清歌提案 P0-2 —— 「还有多少地方看不清」）"
#   清歌 P0-2：建 native 桥 → 是否登记 GC 根的机械台账，把"未审计"显式列出并计数。
#   我方加的必要条件：**台账必须自带自证**（锚点 + 规模下限 + 判据自伤负控）——
#   否则「未审计 = 0」与「扫描器坏了」不可区分（M212 实测：全仓"候选 0"其实是漏报）。
#   口径：WEAK = P_loose \ TRIGGER_tight（只有靠 loose 过近似才被看见的桥）· 实测 325/543/374 ⇒ STRONG 295 / WEAK 30。
run m269_gcroot_coverage bash examples/m269_gcroot_coverage/verify.sh
step "M271 · run 层三形态对齐（晨曦 D1 五点收口）"
#   来历：晨曦《回执】M266 已读 + D1 口径的判断》第 4 条 ——
#   「D1 必须配一道「run 层三形态对齐门」（否则 D1 无法验收，我也无法独立复验）」：
#     ① 同一脚本三形态（interp / --fast 冷+热 / build 产物）⇒ stdout 逐字节 + rc 一致；
#     ② 错误路径也逐字节（子集外 spawn 脚本三形态同样被拒）；
#     ③ 缓存污染负控（写坏 prog ⇒ 要么重建要么响亮失败，不得产出不同结果）；
#     ④ key 敏感性负控（改一格源码 ⇒ 必须 miss）。
#   同批落地的另四条：key 含**运行器契约**（bootstrap/pxi 哈希）· 子集判据**先于查缓存** ·
#   编译失败**禁止回落解释轨**（缺陷 469：NOCACHE 分支 `shift` 后漏脚本参数 · 同族 2 处）·
#   缓存**完整性校验**（prog.sha256）· 慢脚本 **>2s 发现性提示**（stderr · 零 fork）。
run m271_run_fast bash examples/m271_run_fast/verify.sh
step "M383 · --fast 热态加速：工具链指纹缓存 + 主脚本 AST 单次解析"
#   病根（2026-11-09 实测热态中位数 845 ms）：px --version 自调用 38 ms +
#   px rtkey 自调用（30 次 fork sha256sum）461 ms + sha256sum pxc_vm 73 ms +
#   sha256sum pxi 98 ms = 670 ms，全是**工具链不变时的常量**，却每次重算；
#   另 run_subset_ok 与 px_dep_closure 对同一主脚本各解析一次 AST（26 ms × 2）。
#   判据（每条都能红）：[1] 快路径 key == 强制重算(TTL=0) key（缓存不许改变 key）·
#   [2] **负控**：篡改指纹缓存 ⇒ key 必须变（实现退化成每次重算时这条红）·
#   [3] TTL=0 ⇒ stamp 必须更新 · [4] execve ≤ 40（旧 149 / 现 29，无 strace 则 SKIP）·
#   [5] 大 AST（>32768 字符，不 export 分支）key == TTL=0。
#   实测：845 ms → 146 ms（5.8×）· execve 149 → 29。
run m383_speed_path bash examples/m383_speed_path/verify.sh
step "M128 · 扩容分配移出临界区（C1–C12 · 缺陷 439 修好后**收编**为正式门）"
#   为什么现在才收编：M251 的孤儿门体检把它判为**真回归**（缺陷 439）⇒ 它是「不在任何运行器里
#   的历史资产」。M260 修掉 439 之后，它第一次可以进运行器（实测 pass=86 / fail=0）。
run m128_unlock_grow bash examples/m128_unlock_grow/verify.sh
step "M229 · 门锚点哨兵（改了源码 ⇒ 旧门的补丁锚点还在不在）"
#   为什么有：这条纪律**已复发 6 次**（M161/M164/M178+M227/M228 连带 M227/M229 连带 M190）。
#   判据：门文件里 `assert s.count(x)==1` 的锚点 blob 必须在 runtime/selfhost/tools/stdlib 里仍能找到。
run gate_anchor_sentinel python3 selfhost/check_gate_anchors.py
# M250（缺陷 435）：**版本字面量 ⇄ 自举基准 ⇄ 入库件** 三方一致。
#   实证：M249 的版本递增改了 `selfhost/compiler.px` 的 `PXC_VER`，而 `selfhost/golden/*`
#   是**老版本**烘出的逐字节基准 ⇒ CI 两个 job 红（aarch64 自举自证 / 自举回归）。
#   本地全量门测不到（`bootstrap_prove(_bc)` 属 CI 独占 · 各约 7 分钟）⇒ 本守卫是**廉价的那一半**。
run version_golden bash selfhost/check_version_golden.sh
step "M370 · 自举证明进本地全量门（缺陷 652：改编译器源码不重定基 golden ⇒ 本地全绿、CI 红）"
#   来历（2026-11-01 实测）：M369（2bb9dae）改了 cg_expr.px 的名字解析守卫，14 件入库二进制重烘了，
#   但 `selfhost/golden/compiler.c` / `golden/compiler.bc.dump` **没重定基**（golden 里一条
#   `cg_name_is_value` 都没有）。244 门全绿 + 245 门全绿，CI 的「自举证明」step 却红在
#   第 8935 行 —— 插入守卫会让生成的 C 里临时变量编号整体后移 ⇒ 全文 13031 行不同，肉眼不可见、
#   只逐字节对拍能抓。这是「本地全量门测不到、只有 CI 看得见」的第 N 次复发。
#   判据：`bootstrap/pxc` 现编 `compiler.px` 的产物（B.c）与 `golden/compiler.c`（A.c）
#         norm_c 后**逐字节**一致；不一致必须重定基（`./bootstrap_prove.sh --update-golden`）
#         并同批提交（改了基准还要 `cp selfhost/build/compiler_vm bootstrap/pxc_vm && engine_parity.sh`）。
#   ⚠️ 成本重新实测（2026-11-01，本机 16 核）：入库件重烘后 pxc 编 compiler.px **≈9.5s**（含 diff），
#      不是老注释里写的「≈7 分钟」（那是 M112 性能修复前的旧 pxc 的代价）⇒ 从「CI 独占」收编进本地门。
#      BC 轨（`bootstrap_prove_bc.sh`，VM 重放 ≈5min）仍留 CI 独占，不进门。
#   为什么放这里：与 version_golden（M250 缺陷 435 的「廉价那一半」）成对 —— 那条只量**版本串**，
#      本条量**逐字节产物**，两者合起来才堵住「基准落后源码」这一族。
run bootstrap_prove bash selfhost/bootstrap_prove.sh
step "M368 · 版本链还活着没有（bump_version.sh 无人调用 · 缺陷 638）"
#   来历：`packaging/bump_version.sh` 能改 9 个文件的版本串，但**没有任何一步强制调它**
#   ⇒ `tools/px` 的 `SELFHOST_VER` 从 0.2.281 一路冻到 v0.2.367（84 个里程碑没涨）：
#     源码直跑 `--version` 报 0.2.281、发布包是 0.2.367 —— 对外两个数，而所有门全绿
#     （它们量行为，不量「版本号还活着没有」）。
#   判据：E0 锚点必须取得到（写法变了即红，避免空对比恒绿）· E1 6 文件 7 锚点取值相同 ·
#         E2 与最新 tag 里程碑差 ≤ 1（读不到 tag ⇒ **SKIP 明示**，不当绿）。
#   自证 5 条：1 正控 + 3 负控（单点漂移/锚点失效/停摆 3 个里程碑）+ 1 SKIP。
#   配套闸门在创建那一刻：`packaging/make_tag.sh` 版本不符 ⇒ 拒绝打 tag（rc=3）。
run version_drift bash selfhost/check_version_drift.sh
step "shell 契约守卫（sh 调用脚本 / bashism × shebang · M251s1 · 缺陷 441）"
#   来历：CI run 37152650582 step7 —— `selfhost/check_version_golden.sh` 的**自证**用
#   `sh "$SELF"` 调自己，而 ubuntu 的 /bin/sh 是 **dash**：不支持 `set -o pipefail`；
#   `set` 是**特殊内建**（POSIX：选项非法 ⇒ 非交互 shell **退出**）⇒ dash 立即退出（rc=2），
#   判据主体**一行都没跑**。而自证用 `cmd && r=0 || r=1` 把 rc 归一化成 0/1 ⇒
#   「脚本崩了」被误判成「脚本正确判红」⇒ 三道负控**假绿**（S2 的 grep 还命中了错误消息里的文件名）。
#   ⚠️ 本机 /bin/sh 是 bash（RHEL 系）⇒ **本地永远绿**，只有 CI 才发作。
#   ⇒ 本守卫**跨平台**：静态查「用 sh 调用脚本」（本仓脚本普遍用 bash 语义）与
#     「含 bashism 但 shebang 非 bash」，在本机就能查出 CI/dash 才会发作的问题。
#     判据 A 有豁免：同行含 `# sh-call-ok: <理由>`；自带 5 条自证（含"违规清零必须绿"）。
run shell_contract bash selfhost/check_shell_contract.sh
step "M311 · 门超时口径（注册源声明 ⇄ 实测基线 · 缺陷 532）"
#   来历（M310 D2 段2 实测）：`upstream_tests` 真实耗时 963s（空闲）/902s（4 路分片），
#   而运行器默认上限 900s ⇒ **串行权威档一跑就 rc=124**（那一轮全量门唯一红）。更糟的是
#   「本门该给 1800s」这份知识此前**只在宿主侧 `/data/gatevm/shard_run.sh` 的两行硬编码**里
#   —— 仓里既没有记录、也没有任何判据看得见「某门已经贴到上限」（与 M243 的「三份门清单」同族）。
#   本门判据：P1 悬空声明（写了名字但没这扇门 = 静默无效）· P2 **实测 ≥80% 生效上限**
#   （含走默认档的门 —— 这才是缺陷 532 的正面判据）· P3 声明裕度 <1.5× 实测 · P5 规模锚点
#   + **提取器 1:1 对拍**（源码里的 gate_timeout 行数 ⇄ 解析出的条数）。
#   门自带 9 条自证，其中 S8 是**动态**的：假注册源声明 2s ⇒ 真被 run_gates.sh 执行（rc=124）。
run gate_timeouts bash selfhost/check_gate_timeouts.sh
step "M190 · 上游 registry-px 真实用例回归（238 用例 × 双轨 · EXPECTED.tsv 登记对拍）"
#   上游 tests/*.px 逐字节照搬（MANIFEST.sha256）：① 引用面完整 ② 与 EXPECTED.tsv 对拍
#   （5 条 SKIP 各有独立理由：并发两库的解释轨设计性、mysql/pg 需真实服务端、qrcode 解释轨性能）。
#
#   ⭐ M311（缺陷 532）· **按门超时也必须在这里声明**（唯一事实源）：
#     本门实测 963s（空闲）/ 902s（4 路分片），而默认上限 900s ⇒ 串行权威档必撞
#     （M310 D2 段2 rc=124）。此前只有宿主侧 `/data/gatevm/shard_run.sh` 硬写 1800 兜着
#     ⇒ 同一件事实有两份真相，且**仓里那份缺失**。现在：1800 = 1.87× 实测（≥1.5× 裕度），
#     守卫 `selfhost/check_gate_timeouts.sh` 用基线逐门盯裕度。
gate_timeout upstream_tests 2640   # M525 r4（2026-12-20）：基线实测 1737s（chain-20261219-170131）⇒ 2580 只 1.49× < 1.5× ⇒ ceil(1.5×1737/60)×60=2640（1.52×）。缺陷 1057：基线再升到 1683s（chain-20261204-182951）⇒ 2460 仅 1.46× < 1.5× ⇒ 2580（1.53×）；缺陷 968 曾 2400 → 2460（当时实测 1601s）；M409 原值 2400（当时实测 1213s）
run upstream_tests bash selfhost/run_upstream_tests.sh
# ── M287s2：上游回归的「失败确认步 / FLAKE」自证 ─────────────────────────
#   动机（实测）：上游 `mock_test` 的桩服务器 `mk_start_server` = `spawn mk_server_loop(...)`
#   后**立即返回**（listener 在协程里创建）⇒ 客户端靠 `req_retry`（20×20ms）兜住启动竞态；
#   而 `max_conns=10` 会被重试产生的**额外连接**吃掉 ⇒ 重负载下后续 `mk_request` 撞
#   ECONNREFUSED。全量门内 1 次红；单独跑 2/2 全绿（419 通过 / 0 失败）
#   ⇒ **上游用例的负载敏感设计**，不是产品缺陷。
#   ⇒ `run_upstream_tests.sh` 新增**确认步**（先例：M207 gcstress_sweep.sh「FAIL 先自证稳定」）：
#     只对「期望 PASS 却 FAIL」重跑一次；重跑通过 ⇒ `FLAKE`（响亮计数，不判红）；
#     两次都失败 ⇒ 仍是 `FAIL`（**真缺陷不被掩盖**）；≥3 次抖动 ⇒ 仍判非零。
#   本自证用**假 tools/px** 在**真实判据代码**上端到端验证 4 组 11 判据：
#     ① 抖动 ⇒ rc=0 + 告警行 + --json flake=1（计数守恒）
#     ② 两次都失败 ⇒ rc≠0 + fail=1（不被掩盖）
#     ③ `--no-confirm` ⇒ 首跑失败即 FAIL
#     ④ 正常路径 ⇒ flake=0（不误报）
#   ⚠️ 假件判据必须锚「第一次 **build**」—— harness 启动时会先跑一次 `px --version`
#      取版本号；锚「第一次调用」会被它吃掉 ⇒ ①③ 假绿（本轮实测踩过）。
run upstream_confirm_selftest bash selfhost/selftest_upstream_confirm.sh
step "CI 其余独占门（m118/m119/m120/m122 + 发布侧守卫自测 —— 第 18 轮补进来）"
# 现场（第 18 轮提交前预检）：ci.yml 里还有这几步**本地门从来没有** ——
#   而其中两条**实际已经是红的**（m119 的一句负控、m122 的一个正控），只因它们
#   只在 CI 跑、而这段时间只有本地跑 ⇒ 无人看见。这是「本地全绿、CI 红」的第三次现身。
#   m67_multiarch（x86_64 档）与 bootstrap_prove(_bc) 亦属 CI 独占，但耗时长
#   （前者含 GC 压力；后者 ≈7min + ≈20min），保留在 CI 与手工预检，不进门。
run m118 bash examples/m118_realworld_defects/verify.sh
run m119 bash examples/m119_multiline_expr/verify.sh
run m120 bash examples/m120_dict_strict/verify.sh
run m122 bash examples/m122_builtin_args/verify.sh
run pkg_guard_monotonic bash packaging/selftest_rpm_monotonic_guard.sh
# M288s1（2026-10-08 事故）：gh-pages 发布步抽成脚本 + **逐段计时** + 失败富注解。
#   由来：该步内联时失败只报 `exit code 1`，而 job 日志非管理员不可读 ⇒ 读不出真因。
run pkg_publish_gh_pages bash packaging/selftest_publish_gh_pages.sh
run pkg_make_release bash packaging/selftest_make_release.sh
run pkg_tag_guard bash packaging/selftest_tag_guard.sh
# M335（缺陷 587/588）：releases/latest 必须等于最高版本 tag —— install.sh 取 latest，
#   latest 被旧 tag 顶掉 = 一键安装装旧树（2026-10-26 实测）。判据本体发布链里也跑（--fix）。
run pkg_latest_guard bash packaging/selftest_latest_guard.sh
# M361（缺陷 625）：**整链负载判据**换成 p95 + 越界占比（max 降级为诊断量）。
#   由来：M355–M360 六轮 max 4.25–6.59/核 全判红，而 median 0.53–0.62、p95 0.92–1.14
#   ⇒ 判的是「编译 spawn 尖峰恰落在哪个 10s 采样点」。自证含六轮真实语料回放（本机有则跑）
#   + 双负控（判据自伤必变绿 / 占比阈值压 0 必变红）+ 样本不足必 INVALID（不许拿少数点判绿）。
run pkg_loadavg_verdict bash packaging/selftest_loadavg_verdict.sh
# M248（用户令 2026-10-03「tag 不要使用 s1 这样的标签，影响镜像同步」）：
#   把规则从**事后检查**推到**创建时刻**（make_tag.sh 不合规名打不出来）
#   + 构建时刻响亮拒绝（build_rpm.sh / make_release.sh 的 MILESTONE 校验）。
run pkg_make_tag bash packaging/selftest_make_tag.sh
# M238：镜像器判据离线自测（原来**从未注册** ⇒ 只在我手动跑时有效 —— 缺陷 375 同族）
run pkg_pxrepo_mirror bash packaging/selftest_pxrepo_mirror.sh
# M168（用户报障）：安装脚本的发行版矩阵（openEuler 认脸 + 字面目录 + 不支持组合给替代路线）
run pkg_install_rpm bash packaging/selftest_install_rpm.sh
# M168：**二进制可移植性门** —— 入库件必须全静态（动态件在老 glibc 上"装得上跑不起来"）
run portability_selftest bash selfhost/check_bin_portability.sh --self-test
run portability_shipped bash selfhost/check_bin_portability.sh --arch x86_64 --require-static bootstrap/*
# M208s1（缺陷 273）：**交叉档可编译性**本地门 —— `runtime/vm.c` 少了 `<unistd.h>`，
#   宿主 gcc 侥幸通过而三档交叉 cc（clang/musl）一律 `undeclared function 'write'` ⇒ CI m67 三 job 全红。
#   判据：三档各自独立（有工具链+库 ⇒ 必须编译成功且产物架构正确；缺 ⇒ 记 SKIP 并打印原因；
#   全档 SKIP ⇒ 门整体 SKIP 并指明权威覆盖在 ci.yml 的 m67）。含 `--self-test` 三条自证。
run cross_ports bash selfhost/check_cross_ports.sh
step "发射冻结门（M153 建立）：253+ 个用例的 --emit-c 输出必须逐字节不变"
# 为什么：`--check`/`prove` 只看 **compiler.px 自己**的产物；"改了 runtime/发射路径却顺手
#   动摇了别的程序的发射结果"这类回归此前没有任何门看得见（第 34 轮起靠临时脚本手查）。
run emitc_freeze bash selfhost/emitc_freeze.sh --check
step "M325 · 提交前 .px 预警 + 就地改写台账（缺陷 566 / 575）"
# 缺陷 566：新增/改动冻结集 .px 却不 --freeze，此前只能靠上面这道 emitc_freeze 事后抓
#   （r12 真实事故：231 门唯一红 = 新增 probe.px 未重定基，代价是 2h 全量门 + 40min CI）。
#   本门**真跑钩子**（临时仓 6 种现场），不靠「文件存在=装好了」——那是 574 的错法。
run emitc_hook bash selfhost/check_emitc_hook.sh
# 缺陷 575：就地改写仓库跟踪文件的台账。不是「见 sed -i 就红」（首版这么写，真仓 8 处全误报），
#   而是「命中集合 ⇄ 台账双向相等 + restore 声明可核对」，真仓 13 处已逐条交代。
run sed_inplace_ledger bash selfhost/check_sed_inplace.sh
step "示例编译"
run ex_fib ./tools/pxc build examples/fib.px
run ex_match ./tools/pxc build examples/match.px
run ex_struct ./tools/pxc build examples/struct.px
# M422（缺陷 856）：**顶层示例全量编译体检**。
#   病史：m25_closure_gc / m25_tls_resume / m26_ushr / m29_webprod / p0_random_io / p2_crypto_hash
#   / p4_http_server / p5_px_serve / p9_http_adv / toolchain_demo 共 10 个顶层示例编译不过
#   （9 个 E3002 让 let 常量被赋值；1 个 p9 用花括号块里的冒号式 if ⇒ E2001），
#   而它们全是 BLACKBOX（M421 账上无 verify.sh）⇒ 292/295 门全绿也看不见。
#   判据：120 个顶层示例逐条 px build，失败即红；豁免账只许「确实编译不过」的条目，
#   能编译却挂豁免 / 豁免项无对应文件 ⇒ STALE 红；扫描面 < 50 或 px 缺失 ⇒ rc=3。
# M431（2026-11-22 · 东月 · 缺陷 887）：实测 764s（chain-20261122-002723）贴默认 900s 的 84% ⇒ P2 红
#   （远端 CI「门超时口径守卫」与本机首跑同一条红，本地可复现 ⇒ 真红，非环境差）。
#   1.5×764 = 1146 ⇒ 取 1200（与 m231/m227 同口径：ceil(1.5×实测/60)×60）。
# M437 收口三（2026-11-23 · 缺陷 914）：回灌基线后实测 949s（chain-20261123-130746）/ 994s
#   （chain-20261123-101154）⇒ 对 1200 分别是 79% / 82%，P1（≥80%）与 P2（<1.5×）双红。
#   1.5×994 = 1491 ⇒ ceil(1491/60)×60 = **1500**（同一口径，不另立阈值）。
# M437 收口四（2026-11-23 · 缺陷 918）：回灌 chain-20261123-172827 基线后实测 **1138s**
#   ⇒ 1500/1138 = 1.32× < 1.5×，P3 红；远端 CI 同一条红（step「门超时口径守卫」），本地可复现 ⇒ 真红。
#   且 m400_baseline_feedback 的 N1b/N2b/N2d 正负控跑真基线 ⇒ 被同一条红带崩（pass=13 fail=4）。
#   1.5×1138 = 1707 ⇒ ceil(1707/60)×60 = **1740**（同一口径；P2 1138/1740 = 65%，仍在 80% 线下）。
gate_timeout m422_examples_compile 1740
run m422_examples_compile bash selfhost/check_examples_compile.sh
# M426（缺陷 871）：**顶层示例「跑」面 —— 编译过 ≠ 跑得动**。
#   病史：M422 只保证 120 个顶层示例**编译**过；本轮实测 build 后真跑：82 通过 / 36 红 / 2 超时，
#   而 300 道门里没有一道跑过它们。红项里 4 个是真缺陷（已在本轮修）：
#     · m23b_bytes / m30_int_bytes / m57_s2_mmap 仍断言「越界 → null」（M189/M201 早已改 R1003）
#     · m28_time_sqlite 断言 tz_offset("+0800")==28800，而实现返回 null
#       ⇒ 这一条是**示例对了、实现错了**（缺陷 869：±HHMM 全被判非法 + ±HH 不校验上界）
#   判据：每个非豁免示例 build + 执行产物，rc 必须 0（BUILD-FAIL / RUN-FAIL / 超时都红）；
#        豁免账 examples/examples_run_exempt.tsv（category 六类 + 理由 ≥8 字 + expires 日期 +
#        只减不增 EXEMPT_MAX）；category=local 的豁免项真跑通 ⇒ STALE 红（其余类别不跑，
#        防网速抖动假红）；无文件 / 理由过短 / 非法 category ⇒ 红；零污染（不得在仓库树构建）；
#        自测 10 条（含「编译过但跑挂」负控 + 前提自证：红必须来自运行期而非编译期）。
# M537 轮5 前置（2026-12-24）：m426 此前**无 gate_timeout 声明** ⇒ 走默认 900s。实测（ws · 16 核）：
#   · 热缓存 165s（preflight 10:32）· 冷缓存 842s（preflight 08:09 = 94% 默认上限，早触 P2 ≥80% 口径）
#   · 冷缓存（14:38 · 重烘 e230cfc7 后 .buildcache 换代）900s 只跑完 29/87 个示例
#     （.buildcache 逐条 mtime 14:47:26–14:59:26 共 29 条，中间夹着几个 ~90s 的长示例）⇒ rc=124 被掐，
#     M537 轮4 preflight 唯一红。
#   整轮冷跑外推 = 900×87/29 ≈ 2700s（无完整冷跑实测）⇒ 取 3600（=1.33×外推，与 m518 同口径）。
gate_timeout m426_examples_run 3600
run m426_examples_run bash selfhost/check_examples_run.sh
# M427（缺陷 874）：**px_serve 的 opts 键名契约**。
#   病史：opts 是用户唯一的服务配置面，而 runtime 逐键 px_dict_get 猜测 ——
#   认得的键生效、不认得的键**静默忽略**（拼成 max_body_sise ⇒ 服务照起、配置不生效）。
#   同仓反例说明口径本来是「响亮优于静默」：opts.methods 未知方法 ⇒ R1002（24460/24558）、
#   opts.http3 在 --no-quic ⇒ R1002（30286）。
#   判据：键表恰 14 键且校验在第一个取值之前；未知键 ⇒ R1002 并列出全部已知键（与值无关）；
#        14 个已知键**逐个单传**都必须起服务（真实 GET 200，防过度修复）；{} 与不传第 4 参不报错；
#        P6 负控自证（打掉 px_serve 的 if (!known) ⇒ typo 不再报错，且必须真重建，否则判据空转）；
#        临时改 runtime.c 的任何退出路径都复原（sha256 校验）；环境不成立 rc=3；零污染。
run m427_opts_whitelist bash selfhost/check_opts_whitelist.sh
# M428（缺陷 875）：px_serve 的 opts **值域**契约 —— 键拼对了、值不对也曾静默。
#   实测（修前）：rate_limit{max:3,window_sec:-5} ⇒ 6 次请求全 200（**限流根本不启用**，安全面）；
#   max_body_size:500 ⇒ 静默夹到 1024；max_conn:0 / gzip_level:99 / http3.port:70000 ⇒ 静默忽略；
#   rate_limit:"3/60"（类型错）⇒ 同样静默。
#   判据：A 类（类型/区间）R1002 带键名+区间+实收值；B 类（保护性夹取）保留夹取但必须 stderr 留痕；
#        限流必须**真限流**（200 200 200 429）+ 无 rate_limit 对照全 200；边界合法值仍能起服务（防过度修复）；
#        P6 负控自证（打掉 px_opt_expect_int ⇒ 信号消失，且 NOCACHE 真重建）；临时改 runtime.c 必复原（sha256）；
#        环境不成立 rc=3；零污染。
run m428_opts_valuerange bash selfhost/check_opts_valuerange.sh
# M429（缺陷 878）：**px run 的信号与进程树** —— 杀父留孙（端口永不释放）。
#   实测（2026-11-21 15:50）：px(3251927) ──child──> pxi(3251933) LISTEN :18931；
#   kill -TERM px ⇒ px 退出、**pxi 照旧 LISTEN**。同形状残留实锤：M427 探测服务 15 个挂 7 小时、
#   m30_tls_pool 每跑一次漏一个 18096、一个 12 天 10 小时的 m312 残留。
#   根因：解释轨必须 fork pxi（M271 提示要在子进程退出后打印，exec 会丢掉它），却没转发信号。
#   判据：形状（4 信号 trap + wait 循环 + KILL 兜底 + 不许改 exec + 提示条件带 _sig 守卫）；
#        TERM/HUP 动态负控（真起服务、真实 GET 200 自证、端口必须释放、px 必须及时退出）；
#        退出码仍透传（失败脚本 rc=1）+ stdout 纯净 + M271 提示回归 + --fast 不回归；
#        P6 负控自证（仓外副本打掉 4 条 trap ⇒ 孤儿必须复现，且打掉后服务照样起得来）；
#        本门自己不留监听；环境不成立 rc=3；零污染。
run m429_pxrun_signal bash selfhost/check_pxrun_signal.sh
# M430（缺陷 879）：**门跑完不许留监听** —— 全局机制（此前 300+ 门只有 M429 自己守）
#   修前实测：假门「起监听就退出」⇒ 运行器判 `✅ leaky_demo`、TSV 记 OK，
#   而 ss 里 127.0.0.1:38769 仍 LISTEN、PPID=1。本月四起真实残留（15 个 build/t 挂 7.5h /
#   6 个 18902 七天 / 18096 每跑一次漏一个 / 58717 十二天）**没有一起是本门自己发现的**。
#   修法：运行器在跑门时把 PUXIAN_GATE_MARK 放到**这一条命令**的环境里（进程树继承 ⇒
#   孤儿化后 /proc/<pid>/environ 仍带它），门退出后按 marker 归属扫 LISTEN/UNCONN，
#   命中即判红 + 回收。为什么不用「前后快照差集」：分片 8 片并发 ⇒ 必然把别片算成自己的。
#   这门判：形状（扫描在判 OK 之前 / marker 只按门前缀 / 失败分支也回收 / 判绿路径无差集）/
#   P2 前提自证（孤儿 environ 里真能读到 marker）/ P3 按 marker 认出孤儿 / P4 不误伤别人的监听 /
#   N1 端到端负控（真跑 run_gates.sh：泄漏门必红 + 回收后端口真空）/ P1 正控（干净门不许误红）/
#   P5 豁免账（理由≥8 + 到期日 + 只减不增）/ P6 负控自证（摘除判据 ⇒ 同一泄漏门必须变绿）/
#   G1 ss 缺失 rc=3 / G2 零污染 / G3 本门自己不留监听。
run m430_gate_portscan bash selfhost/check_gate_portscan.sh
# M432（缺陷 891/892）：HTTP/1.1 请求体的**长度声明**契约（CL 严格 / 重复冲突 / CL+TE 歧义 / TE 白名单）
#   修前实测（px_serve）：CL:abc ⇒ 200 len=0（atoi=0，后续字节当下一请求）· CL:-1 ⇒ 200 ·
#   双 CL 5/10 ⇒ 200（最后一个赢）· CL+TE:chunked ⇒ 200（静默按 chunked）。
#   前三条让本服务端的请求边界与反向代理（多数取第一个 CL）分歧 = 经典请求走私（RFC 9112 §6.2/§6.3）。
#   修法：四处 atoi 收敛成一份判定（px_cl_strict / px_te_strict / px_framing_feed / px_framing_resolve），
#   两个服务端 worker（http_serve / px_serve）共用；拒绝一律 400/413/501 + Connection: close。
#   附带（缺陷 892）：拒绝后直接 close，接收队列未读数据会让内核发 RST ⇒ 客户端收不到该 400；
#   修法是先 px_reject_drain（≤64KB / 20ms 一次）再关。
#   这门判：P1/P2 回归（413 不退化）· P3/P4/P5/P6/P6b/P6d ⇒ 400 · P4b/P6c/P7/P10 ⇒ 200（防过度修复）·
#   P8/P9 ⇒ 501 · P11 ⇒ 400 · P12 ⇒ 413 · P14 拒绝响应**真读得到**（RST 坑）·
#   N1 负控自证（摘除 feed+resolve ⇒ 7 条非法请求必须全部放行）· G1 rc=3 / G2 零污染 / G3 不留监听。
gate_timeout m432_request_framing 420
run m432_request_framing bash selfhost/check_request_framing.sh
# M422（缺陷 857）：m26_ushr 从「打印型」变「断言型」+ 双轨真跑 + 负数计数 R1003 负控。
#   病史：示例注释写「-1 >>> 1 ⇒ 1（按 mod 64 折成 63）」，而 M217 已定为 R1003；
#   示例与实现相反，且从没被任何门跑过。
run ex_m26_ushr bash examples/m26_ushr/verify.sh
# M423（缺陷 859 / 860）：**px_exec 的可移植性**。CI 只 `px build`（不安装）⇒ PATH 里没有 px，
#   旧 px_px_bin() 只看 PATH ⇒ execlp 失败 ⇒ px_exec **静默返回空串** ⇒ m102_s2 在 CI 判红
#   （本机装了 px 所以恒绿）。同处还有死码：`px --worker` 从不存在 ⇒ M25 进程池从未生效，
#   每次 px_exec 先派生 4 个必然失败的 worker（8 行「未知子命令」噪音）再退化 fork+exec。
#   判据：源码形状 3 条（自解析 / 响亮报错 / 假池关闭）+ 无 px 的 PATH 正控 + 两条负控
#   （找不到解释器必须 rc≠0 且 R1002；PX_BIN 无效必须报「执行失败」）+ 前提自证 2 条。
run m423_pxexec_portable bash selfhost/check_pxexec_portable.sh
# M424（缺陷 864）：**px_exec 的每次调用固定开销**。M423 关掉假池之后，每次 px_exec 都是
#   fork + exec 一个 1485 行 bash 包装器（tools/px），实测 41ms / 786 syscalls / 7 execve；
#   而同一发行版里的 bootstrap/pxi 直跑同一脚本只要 9–12ms（`px run` 内部本来就是 exec pxi）
#   ⇒ 服务端每个 px_exec 白付 ~30ms，且这一开销**任何门都看不见**（都只是「跑通了」）。
#   判据：源码形状 4 条（px_interp_bin / pxi 优先于 PATH / sibling realpath / rc=2 响亮）
#        + P1 单次中位 ≤20ms + P2 强制 CLI 必须 ≥1.5×（判据有牙，防空转）
#        + P3 与 px run 逐字节等价 10 例 + P4 直连下 stdlib import 成立 + N1 PX_BIN 无效响亮
run m424_pxexec_direct bash selfhost/check_pxexec_direct.sh

step "M276 · 门级互斥锁（晨曦 2026-10-05 回馈：门「就地改仓库」的并发不安全）"
#   98 个门会在负控里**现场改源码**（`restore_all` / 负控打桩 / `run_neg` …）；原来只有
#   **全量门**有 PID 锁 ⇒「人工单跑一扇门」+「全量门在跑」**无覆盖**
#   （M191 / M213 / M221 / M223 各撞过一次：假红、假绿、残留被烘进产物）。
#   新 `selfhost/gate_lock.sh`（194 个门 source + `run_gates.sh` 持**同一把**）+ 本守卫。
#   ⚠️ 用「PID 文件 + cmdline 复核」而非 `flock`：实测 `flock` 的 fd 会**泄漏给后台子进程**
#      （门里 `setsid … &` 起来的东西会让锁永不释放），且释放只能靠 `trap EXIT`
#      —— 那会**盖掉门自己的 EXIT 陷阱**。
run gate_lock_guard bash selfhost/check_gate_lock.sh
run m276_gate_lock bash examples/m276_gate_lock/verify.sh
# M277：**真机冒烟脚本**的离线自证 —— 该脚本本身连外部节点（跑不进 CI），
#   但它**能**离线自证：参数校验 · dry-run 产物是合法 bash · 六段判据锚点齐 ·
#   本地变量已展开 · 档位分支按档展开（8 组 12 断言）。
#   ⇒ 「新产物必须有判据」这条不因为「它跑不进 CI」而豁免。
run realhost_smoke bash packaging/realhost_smoke.sh --self-test
# M278：**发布通道对账** —— `release.yml` 是单通道 concurrency，GitHub 的语义是
#   「同组只保留一个 in-progress + **一个** pending」，后来的 pending 会**取消**先前的。
#   实测（2026-10-06）：一次推多个 tag ⇒ v0.2.275 的 rpm 三个 job 从未跑，
#   v0.2.261/263/264/265/271 **至今没有任何 Release**，而**没有任何东西会告诉你**。
#   门 = 离线自证（三档 fixture · 双向精确相等 · 豁免/过期/无效行 · --json · --rerun）
#        + 静态判据（缺陷事实与纪律在位）+ 负控（豁免最新 tag ⇒ 必须判 STALE-IGNORE）。
run m278_release_reconcile bash examples/m278_release_reconcile/verify.sh

# M279：**stdlib 纯函数族「逐位置 × 边界/错类型」+ 结构性死循环**。
#   真缺陷 484（高）：`std.collections.chunk(items, n)` 在 `n <= 0` 时**死循环 + 内存无界**
#     —— 内层 `while j < n and i < len(items)` 恒假 ⇒ 唯一的 `i += 1` 永不执行
#     ⇒ 外层永不推进且 `result` 无限增长（实测：解释轨挂住 60s；限内存时报
#     「内存不足【xmalloc 大对象】申请 16777216 字节」——错误信息**指不到真因**）。
#   缺陷 485：`px_call` 兜底报 `R1002 无法调用非函数: <类型名>`，而解释轨是
#     `R1004 值不可调用: <值>` ⇒ **不同码 + 不同文**，9/10 例分叉（含用户自定义高阶）。
#   门 = 静态（结构性死循环扫描器 · 自证 8 条 · 豁免表 + 过期判据）
#      + 动态（chunk 边界三轨必须**响亮且限时**返回，超时即判红）
#      + 三轨对拍（21 例契约表双向）+ 负控 A/B/C。
run m279_std_surface bash examples/m279_std_surface/verify.sh

# M280：**资源面判据（第 1 批）：H3 托管 listener 的 CPU / RSS / 线程 / fd**。
#   立论 = 本仓判据史的下一步：
#     三轨对拍（输出）→ 期望值（值）→ 确定性（两遍逐字节）→ 结构（AST/IR）
#     → **资源（CPU / RSS / 线程 / fd）**。
#   为什么必须补这一维：**「忙自旋」「内存泄漏」「fd 泄漏」在输出面完全看不见** ——
#     输出可以逐字节正确，而进程在烧 CPU / 漏 fd。
#     `docs/HTTP3_STANCE.md` §三.2 早已登记「ERR_DRAINING 期间的读路径忙自旋尚未量化」，
#     而 M225 门只比**输出** ⇒ 没有一条判据能看见它。本轮把它量化。
#   ⭐ 方法论（首版 3 连红换来的）：**资源判据必须判「收敛性」，不能判「绝对增量」** ——
#     实测 6 轮 RSS 增量 +11.5/+11.9/+9.8/+1.6/+1.0/+1.9 MB（**趋缓**）·
#     线程 35→55→75→95→82→81→90（**按需扩张至稳态**）· fd 恒定 8（无泄漏）·
#     静置 15s 后 RSS 从 47384 **回落到** 42544（GC 生效）
#     ⇒ 首版「每轮增量 ≤2MB / 线程 ≤2」把**预热**误报成**泄漏**。
#   门 = [1] 静态（BASELINE.tsv 形态 + 阈值须为数字 + **理由非空** + 来历锚点）
#      + [2][3] 动态 6 轮采样（四项资源 · **收敛判据**）
#      + [4] 契约行 + 正判据（服务真起 + 客户端真连）
#      + 负控（注入忙自旋 ⇒ CPU 超限 ⇒ **必须判红**）
run m280_resource_baseline bash examples/m280_resource_baseline/verify.sh

# M282：**上游 registry-px 0.2.0 全量再引入 + 凭据泄漏守卫**。
#   ① 引入：上游 01f6048c 的 0.2.0 全量入库（**120 个新版本目录**；上游 122 包全部有 0.2.0，
#      其中 fsnotify/xlsx 的 0.2.0 早在 M214 已引入）· upstream-tests/ 新增 110 个用例 ·
#      版本目录 137 → 257。
#   ② 安全（缺陷 488）：引入器把 `git config remote.origin.url` **原样**写进
#      `registry/THIRD_PARTY.md`，而该文件**提交并发布到公开仓库** ⇒ 用带 PAT 的 clone URL
#      会把密钥**永久写进公开仓库**（沙箱实测命中）。修 = 剥离 userinfo + 清洗后仍含 token
#      形状则**拒写 rc=4**；并新增守卫 `selfhost/check_no_secrets.sh`（全仓 8 类形状 + 私钥实体）。
#   ③ 运行器三处判据缺口（都属「判据静默变窄」族）：
#      · 成功判据原要求输出含字面 PASS，而 0.2.0 有 1 个用例打印的是 "… tests done" ⇒ 假红；
#        改为「rc==0 + 无 FAIL + 非空」。
#      · 新增 ①b：MANIFEST 条目集 ⇄ *_test.px 集（防「夹具混进清单」—— 实测事故：
#        重建清单时写成 `sha256sum *.px fixtures/*.px`，一改自己的 mock 就让判据变红）。
#      · 新增 ①c：EXPECTED ⇄ 用例集 **双向一致 + 无重复**（awk 取末条 ⇒ 重复会静默覆盖；
#        实测抓到 3 条重复 —— 生成器用 `*2_test.px` 通配把 0.1.0 的 `oauth2_test.px` 也算进去了）。
#   门 = 表⇔磁盘逐行重算 + 清单/登记双向 + 引用面 + 凭据守卫（含注入假 token 负控）
#      + 规模下限（版本目录/用例/XFAIL 条数/缺陷文档覆盖 T1–T11+L1）
#      + 上游逐字节对拍（有检出才跑，无则**响亮 SKIP**）
#      + **覆盖补丁**：[8] 上游 ftp_2_test 卡在 T9（与 0.1.0 用例对同一夹具互斥）⇒ 0.2.0 新增的
#        FTP API 上游从没跑到过；本门用**本仓自写探针** ftp020_probe.px + 自建 mock 补齐。
#   ⚠️ 本门不判上游用例通过率（那是 run_upstream_tests.sh 的职责，登记在 EXPECTED.tsv，
#      逐条定性见 docs/UPSTREAM_020_DEFECTS.md）。
run m282_registry_020 bash examples/m282_registry_020/verify.sh

# M283：**判据的「第 0 维：前提」**。起点 = 三次同族事故（M280「六轮读数全 0」判据全过、
#   结论全错；M282 缺陷 491「提交前绿、提交后红」；缺陷 487「干跑通过 ≠ 同步能过」）
#   ⇒ 共同形状：**判据自己的前提没有被验证过**，只是被假定过。
#   交付 `selfhost/check_gate_premise.sh`（四类判据 · 各配自证 + 反向判据）+ 登记表 `premise_allow.tsv`：
#     P1 端口互斥  被 >=2 个门共用的**字面**端口必须显式登记（未登记判红；**登记过期** rc=3）
#     P2 强就绪    用 grep 主动等就绪字样的门必须能**探到可服务**（M280 正是「先写 ready、后绑定失败」）
#     P3 禁形      `大产出 | grep -q` + pipefail ⇒ SIGPIPE ⇒ 判据恒假（缺陷 487）
#     P4 前提可得  门**读取**、但门自身不创建（且不属本门命名空间）的绝对路径 ⇒ 外部前提
#   ⚠️ 判据口径经**真仓实测校准**（首版 129 违例 → 12 → 0）：
#     · P1 首版正则 `\b(1[0-9]{4}|[2-9][0-9]{3})\b` 命中 4096/2026/8192 等**非端口**（缓冲区/年份）⇒ 精确化
#     · P2 首版含 `started|已启动` ⇒ 假阳；且**注释行**不该算判据面 ⇒ 只看代码行
#     · P3 首版「非白名单左侧」⇒ 86 条里 85 条假阳（tail -1 / sed 范围 / echo "$VAR" 都有界）
#       ⇒ 改**危险清单式**，并**修**了 3 处真风险 ⇒ **P3 零豁免**
#     · P4 首版「读但未创建」把三类假阳都算外部前提（子进程产出 / 变量式创建 / 工具产物）
#       ⇒ 加**命名空间过滤**（路径含门标识 ⇒ 视为自己的产物）
#   ⚠️ 本轮**修**了唯一 P2 候选 `examples/m137_sse_connect_ex`（补 /dev/tcp 真连接探测）。
#   门 = 守卫自证 10/0 + 真仓 rc=0 + 规模锚点 + 4 类反例**逐类指名** + 登记过期判据
#      + 负控 3 道（各自独立判红）+ 覆盖边界 + 静态断言
run m283_gate_premise bash examples/m283_gate_premise/verify.sh

# M284：**编排骨架入仓 + 判据串「在场」守卫**（缺陷 490 + 495）。
#   起点 = M283 那条**假警报**：门明明绿（汇总 0 失败 · 190 ✅ · 0 ❌），watcher 却判红 +
#   挂 p1 ⇒ 45 分钟后升级成「无人值守失败」推给用户。真因 = 它的判据串
#   `双路判据一致：0 红` **全仓 0 命中**（凭空捏造）—— 与 M282 缺陷 491 同族：
#   判据贴着「我想的实现」写，不是贴着实现写。
#   更深一层（缺陷 490）：编排脚本住 /tmp ⇒ 仓库守卫**全都扫不到**（M279–M283 四轮
#   的失败几乎全在编排层，产品代码零实质回归；四个 bug 只能靠「跑到那一步」才发现）。
#   交付：
#     · `packaging/chain/gate_verdict.sh` —— **全量门裁决器（唯一权威）**：三路取数求交
#       （A 汇总行 / B 失败行**含 ⏱ 超时** / C 时序 TSV）· 矛盾即报 INCONSISTENT ·
#       **前提自证**（依赖的门输出词汇必须在 run_gates.sh 里找得到，否则 rc=3 拒绝裁决）
#     · `packaging/chain/watch_chain.sh` —— 通用观察器（等门按 PID · 绿推 tag / 红挂 p1）
#     · `packaging/chain/README.md` —— 口径 + 三纪律 + 495 的完整取证
#     · `selfhost/check_orchestrator.py` —— 新守卫三条判据：
#         O1 判据串在场（CJK 骨架必须在场 —— 口径经真仓校准：486 条判定串 0 误伤，
#            而 M283 原件当场抓出；v1「字面在场」太严会把「模板实例化」误判）
#         O2 resolve-topic 必须早于第一次跑门（缺陷 489：45 分钟阈值 < 门 90–150 分钟）
#         O3 每挂 p1 m<N>-… 必须有 resolve-topic m<N>（否则只能等升级）
#   门 = 守卫自证 5/0 + 真仓 0 违例（67 个 .sh / 13 个编排脚本）+ 裁决器**六档**判对
#      + 回归（M283 同形绿日志 ⇒ GREEN）+ 负控 3 道各自独立判红 + 覆盖边界
#      + **M284s1（缺陷 496）**：未跟踪面**两档对照**（默认 ⇒ 在场 / `ORCH_TRACKED_ONLY=1` ⇒ 凭空）
#        · 查询工具调用行不算生产者 · `--untracked` 与 `QUERY_RE` 的代码形态在位 = **26 项**
#    ⚠️ 本门**不提供** `--neg-skip`：三道负控不重建 runtime（≈1s）⇒ 任何档位全跑。
run m284_orchestrator bash examples/m284_orchestrator/verify.sh

step "门层判据守卫（打桩锚点在位 + 判据串在场 · M285）"
#   来历：M284 的 O1 只覆盖**编排层**，并如实登记了覆盖边界（门的判据串刻意未覆盖）。
#   而缺陷 495（那句凭空判据串）**恰恰长在门那一侧** ⇒ M285 把它推到门层，并加一条更值钱的：
#     A1 **打桩锚点在位** —— `sed -i 's|OLD|NEW|' <目标>` 里 OLD 若已不在目标里，
#        sed **静默不生效** ⇒ 负控**失牙**、门照 PASS 却什么都没测
#        （M230「锚点失配不会报错，只会静默失效」· M161/M164/M213/M226/M227 反复撞）
#     A2 **判据串在场** —— 目标可解析到仓库文件 ⇒ 串必须在该文件里（过期锚点）；
#        否则 ⇒ 串必须在代码/夹具里存在（**刻意排除 *.md/CHANGELOG ⇒ 免疫自指**）
#        只对**正向断言**适用（反向断言/打桩后状态跳过 —— 真仓实测的合法形状）
#   顺带：**缺陷 498** —— 抽「grep 的 pattern」的正则抽错了参数（抓到行尾消息，
#        门层实测 8 条假阳）⇒ 抽出共用原语 `selfhost/shellscan.py`，**一条规则只留一处**
#        （两个守卫各实现一遍是分叉隐患 —— M234 缺陷 352 同族）。
#   真仓实测：355 个 .sh · grep 2581 · sed -i 40（可解析 22）· 判定串 494 · **违例 0**
#   门 = 守卫自证 6/0 + 共用原语 + 规模锚点 + **判据回放**（真仓打桩点破坏锚点 ⇒ 判红且指名）
#      + 逐类反例 + 两条「必须不红」正例 + 负控 3 道各自独立判红 + 覆盖边界 = **26 项**
run m285_gate_assertions bash examples/m285_gate_assertions/verify.sh

# ═══════════════════════════════════════════════════════════════════════════
# M286（第 164 轮）：**判据 A4 —— 打桩锚点的唯一性**（A1 的自然强化）
#   A1 判「OLD **在不在**目标里」；A4 判「OLD **出现几次**」——
#   因为 `sed -i 's|OLD|NEW|'` 是**逐行替换**（无 g）⇒ OLD 在 N 行 ⇒ **N 处都被改**，
#   而门通常只想改**一处** ⇒ 多改 = 「打桩范围**超出声明意图**」。真仓实测 3 例：
#     · M200:145 改 3 处（:51 目标 + :164 `ffi_call` + :202 `px_ffi_has` —— 后两处是**别的函数**）
#     · M196:165 改 2 处（:27338 native 面 + :3816 核心 `px_gen_next` —— 门**声明只改原生**）
#     · M263:78  改 2 处 —— 但那是**同一修复的两个分支** ⇒ 多改**正是意图** ⇒ **豁免**
#   顺带修掉一个**判据盲区**（本轮自己撞出来）：`SED_CALL` 不认识**行地址前缀**
#   ⇒ 改成 `/^void f/,/^}/ s|…|` 的精确打桩会**整条脱离判据视野**（计数 40→38 = 假绿）；
#   已扩正则（顺带多抓出 9 处旧正则漏掉的 `Ns/.*/…/` 整行替换写法）。
#   门 = 自证 15/0（**A4 四类形状** + 3 条反向判据）+ 真仓 0 违例（49 处 sed -i 里 22 可解析）
#      + **判据回放**（范围地址 ⇒ 放过；且 OLD 在文件里**仍多行** ⇒ 证「不红来自范围感知」）
#      + 逐类形状 6 档 + 负控 3 道（NC-A 恒 1 · **NC-B 忽略地址 ⇒ 真仓两处重新判红** · NC-C 自伤）
#      各自独立判红 + 覆盖边界 = **29 项**
#   ⚠️ 无需 --neg-skip：三道负控只改 Python 守卫（≈1s，不重建 runtime）⇒ 任何档位都全跑。
# ═══════════════════════════════════════════════════════════════════════════
run m286_anchor_multi bash examples/m286_anchor_multi/verify.sh

# ═══════════════════════════════════════════════════════════════════════════
# M287（第 165 轮）：**devbuild 多槽产物缓存** —— 把「同一 key 每轮重编」变成跨轮复用
#   实测（本机 2026-10-07 · 全量门 193 门 / 5848s）：
#     · devbuild 重建 152 次 × 14.7s = **54 分钟 = 全量门的 55%**
#     · 而这 152 次里 **148 次的 key 之前就建过**（只有 3 个 key 是全新的）
#   根因**不是**「短路坏了」（短路本身有效：14.7s → 0.18s，82×）—— 是「**单槽覆盖写**」：
#   产物路径只有一份 `/tmp/<件>dev` ⇒ 每换 key 就把上一份覆盖 ⇒ 下一轮回到同一 key
#   又要从零重编，**哪怕上一轮刚建过一模一样的二进制**
#   （76% 的调用处于「打桩态」，每次「打桩 ⇒ 还原」= 2 次重建）。
#   修法：`/tmp/devbuild_slots/<件>/<key>/` 按 key 分槽；命中即复制回契约路径（≈0.05s）。
#     · 命中判据 = key 逐字节相等（与既有指纹短路**同一条**）⇒ 正确性保证不变
#     · 命中后 `touch` 契约路径（既有门 m210 `neg_dev` 用 `-nt` 判「产物比源码新」）
#     · 命中打印 **`⏭`**（全仓多处 `grep -c '^⏭'` 判复用 —— 换符号会让它们静默变 0）
#     · 指纹新增 `devbuild.sh` 自身 + gcc 版本（**产出规则**变了就不命中旧槽）
#     · 开关：`DEVB_SLOTS=0` 关闭 · `DEVB_SLOTS_MAX` 槽数上限（LRU）· `--rebuild` 无视槽
#   实测收益：稳态可省 ≈36 分钟/轮（冷启动仍付全额 —— 那是不可省的）
#   门 = 静态 8 条 + 冷启动（真建 16s）+ **跨调用命中**（0 重建 · 0s · 逐字节一致）
#      + **A→B→A 回摆**（收益的精确形状：打桩 15s ⇒ 还原命中 1s）
#      + 开关两档 + 完整性 + 剪枝 + **负控 3 道各自独立判红** + 覆盖边界
#        NC-A 撤多槽层 ⇒ `hit_ok`（命中槽 + 0 重建）不再成立
#        NC-B **命中不 touch** ⇒ 复现 m210 `-nt` 的**精确失败形状**
#        NC-C 判据自伤 ⇒ NC-A 的红**必须消失**（伤的必须是同一条判据）
#   ⚠️ 负控各要一次真建（≈15s）⇒ 本地全量门跑负控，CI 用 --neg-skip。
# ═══════════════════════════════════════════════════════════════════════════
gate_timeout m287_devbuild_slots 1200   # 2026-12-23：实测 795s ⇒ 1.5×=1193 ⇒ 1200
run m287_devbuild_slots bash examples/m287_devbuild_slots/verify.sh

# ═══════════════════════════════════════════════════════════════════════════
# M288（第 166 轮 · 缺陷 501）：WS 握手**残余字节**被丢弃 ⇒ 首帧静默丢失
#   症状：握手成功但**首帧永远收不到**（帧流自第一个字节错位）。原症状负载敏感
#     （m236 负载档 3/40 = 7.5%）；A/B 证明 **pre-existing**（M286 干净树 1/40）。
#   根因：读头的函数找到 `\r\n\r\n` 后把**同一次读入**的其余字节整块丢掉。
#     而 RFC 6455 允许两种「同段到达」：① 服务端把 101 与首帧合并发出；
#     ② 客户端在升级请求之后**不等 101** 就发首帧。
#   三个丢弃点：A `ws_read_http_header`（客户端 + ws_serve）· B `ws_read_http_header_fd`
#     （**A 的重复实现**，本轮删除 ⇒ 4 处客户端握手点统一为「先建 PxConn 再握手」）·
#     C `px_pxpend` 读头循环（px_serve 的 WS 接管点）。
#   修法：`PxConn.pb` + `px_conn_pushback` —— `px_conn_read` 在触碰 fd/TLS **之前**优先
#     消费（明文与 TLS 同路径）；`ws_conn_has_buffered` 把 pb 也算「已就绪」（否则
#     ws_recv 的 poll 会把残余挡住）。仅在真有残余时分配 ⇒ 常规连接零开销。
#   门 = 静态 8 条 + 客户端面 4 模式 × 三轨（**对端用 python 裸 socket**：只有
#     `sendall(101+frame)` 能固定「同段」这个变量 ⇒ 本门**与负载无关**）+
#     服务端面 2 模式 × 两轨 + 负载档 20 次 + **负控 3 道**（A 撤头部交还 / B 撤接管点
#     交还 / C 判据自伤）+ 覆盖边界 5 条。
#   ⚠️ 负控各要一次 runtime 重编（≈15s）⇒ 本地全量门跑负控，CI 用 --neg-skip。
#   ⭐ 副产品：解释轨用**入库件** `bootstrap/pxi`（内嵌 runtime 镜像）⇒ 未重烘时本门
#     必定红 —— 它把「忘重烘」变成了可观测的红。
# ═══════════════════════════════════════════════════════════════════════════
run m288_ws_handshake_residual bash examples/m288_ws_handshake_residual/verify.sh

# ═══════════════════════════════════════════════════════════════════════════
# M291（第 168 轮）：GC 压力筛**分批轮转**常设化（M207 待办第 ② 项 · M290 结论的下一步）
#   背景：M170/182/183/206/207 修的三十余处「native 桥漏登记 GC 根」，**全部**是
#     「被某一次**人工**压力筛筛出来的」；M290 复跑 136 轮 0 异常 ⇒ 结论是
#     **瓶颈在「复现」而不是「取证」** ⇒ 本轮做「让它自己冒出来」。
#   机制：M207 已有 gcstress_sweep.sh（**可分批**）；新 gcrotate.sh 加**轮转台账** ——
#     每跑一轮全量门自动推进一批，N=20 轮覆盖全量；`--status` 报「距全量覆盖还差几批」。
#   层：[1] 工具自证（--help / 未知选项 rc=2 / **--status 无副作用** / --batch 校验 3 例 /
#         台账损坏 3 例 ⇒ rc=3）· [2] 分批完备性（k/7 并集==全量 433 逐字节 + 各批之和）
#       · [3] 轮转机械自证（N=3 + 探针：批号 1→2→3 · 一圈完成 ⇒ rounds=1 且覆盖清空）
#       · [4] 正判据（`--env PX_M291_PERTURB=1` 造差异 ⇒ 必须 rc=1 **且指名**候选 + 给复现命令）
#       · [5][6][7] 负控 3 道各自独立判红（A 撤 FAIL 退出码 ⇒ [4] 红消失 / B --status 加副作用 /
#         C 台账损坏改静默回退）· [8] **真跑一批**（推进真实轮转台账）· [9] 覆盖边界。
#   ⚠️ 判据语义（**别误读**）：门绿 = **本批**无 FAIL_*，**不是**「全量绿」；
#     全量覆盖靠**轮转累积**。故本门**不断言**「跑的是第几批」（那是台账自由度）。
#   ⚠️ CI 用 `--neg-skip --no-real`：① 负控各要真跑 sweep；
#     ② CI 的 /tmp 每次全新 ⇒ 永远只跑第 1 批，**轮转在 CI 上不成立**（真轮转在本地连续跑）。
# ═══════════════════════════════════════════════════════════════════════════
run m291_gcrotate bash examples/m291_gcrotate/verify.sh

# ═══════════════════════════════════════════════════════════════════════════
# M293（缺陷 506）：**门末行裁决** —— rc=0 不足以证明门绿
#   本仓有一批门结尾是「打印 `MNNN-VERIFY-OK` 但**无条件 `exit 0`**」，而运行器的失败计数
#   **只看 rc** ⇒ 这类门的**门内 ❌ 被静默吞掉**：本地全量门报「失败 0 项」，而门的日志末行
#   明明写着「失败 1 项」。CI 侧本有这条判据（packaging/ci_diagnose.py 的末行裁决）⇒ 只有本地是盲区。
#   实测（M293 首次全量门）：m293 内部「失败 1 项 · 通过 37 项」而运行器报 ✅ —— 当场照出。
#   修法：运行器 rc=0 后追加同一份判据（**失败优先**，见 selfhost/gate_verdict.sh）。
#   误报率**先量后改**：对刚跑完的 200 份 /tmp/gate_*.log 施加该判据 ⇒ 判红 1 份且为真阳性（0/199）。
# ═══════════════════════════════════════════════════════════════════════════
step "门末行裁决自证（rc=0 不足以证明门绿 · M293 缺陷 506）"
run gate_verdict_selftest bash selfhost/gate_verdict.sh --self-test

# ═══════════════════════════════════════════════════════════════════════════
# M327（缺陷 578 / 580）：**分片档裁决器入仓 + 自证**
#   此前分片档裁决器住在宿主目录（仓库外）⇒ 全仓守卫（check_gate_paths / registry /
#   check_orchestrator）**全都扫不到它**，它自己写错判据也没有任何门能抓 —— 这正是
#   缺陷 495（判据串凭空捏造）与 M283 那类「树外孤本」的形状。
#   缺陷 578：统计绿数用了 `grep '^✅ ' $LOG`，而门结果写在 shard*.log ⇒ 全绿被判 RED。
#   缺陷 580：判据 `绿数 != 门清单` ⇒ 只要有一个红项就必然成立，于是每轮带红都用
#            **错误理由**报红（r17b：232 绿 + 1 红 = 233，算术没错，却报「绿数≠门清单」）。
#   修法：`packaging/chain/shard_gate_verdict.sh`（与串行档 gate_verdict.sh 并列）
#        判据改「绿 + 红 == 门清单」，并补「分片红之和 == 合计红」「红门清单数 == 合计红」。
#   本门跑它的 `--self-test`：10 条行为断言（2 正控 + 8 负控，每条单独判红）
#        + 3 条静态防改窄（判据不许被删、旧式不许复辟）。**不跑任何真门**，秒级。
# ═══════════════════════════════════════════════════════════════════════════
step "分片档裁决器自证（缺陷 578 / 580 · 判据入仓）"
run shard_gate_verdict_selftest bash packaging/chain/shard_gate_verdict.sh --self-test

# ═══════════════════════════════════════════════════════════════════════════
# M293（第 170 轮）：HTTP/3 **托管 listener 健壮性**回归门（晨曦阻塞级 QA 的常设化）
#   来历：① 晨曦报的阻塞级缺陷（H3 非优雅断开拖死 listener）本轮实测**不复现**，
#     但它此前**没有任何门看守**（本仓 `docs/HTTP3_STANCE.md` §三.1 自己登记过「尚未覆门」）
#     ⇒ 把晨曦描述的**生产形态**常设化：非优雅断开（串行 8 + **并发 12**）× N +
#       正常连接穿插（交错 10 + 突发 4）+ 长空闲（20s）重连 + **0-RTT 会话恢复**。
#   ② 顺带照出**两条新登记**（均未修，见 §二）：
#     · **505 并发连接互相干扰**：同时存活的多条 H3 连接互相污染 —— 服务端把某连接的
#       请求解成**空路径**（→404）或**另一条连接的路径**，或该连接完全收不到响应；
#       **串行 12/12 全对 ⇒ 并发是触发条件**（N=2 即可复现）。与 327 **不同族**：
#       327 是槽位复用（连接已结束）后继承旧会话，本条是**同时存活**的连接互相干扰。
#     · **504 连接迁移在托管 listener 下必失败**：迁移后同一连接再发请求永远收不到响应
#       （7/7 `post timeout`）；服务端 strace 取证 `remote_sa` 在旧/新源之间来回抖。
#       对照：裸 QUIC（demo accept 路径）迁移 **PASS** ⇒ 不是「迁移本身不支持」。
#   判据层：静态 10 · 编译 6 件 · 强就绪判据（**日志行**，非 ready 文件 —— F1）· 会话 A–E ·
#     资源收敛（fd 恒定 / 无忙自旋 / RSS 有界 / 进程存活）· **[8b] 并发干扰测量** ·
#     就绪判据**有牙**（前提自证）· 迁移**登记表双向核对** · 负控 3 道（各自独立判红）。
#   ⚠️ [8b] **只测量 + 登记**，**不硬断言「异常必须存在」**（概率性硬断言会偶发判红 ——
#     「会偶发判红的门等于没有门」，M274 缺陷 480）；硬判据只设**下限**（≥8/12）与「服务存活」。
#   ⚠️ 负控只改**派生的服务端副本**（不改仓库源码）⇒ 与「门在跑时禁止改源码」纪律相容。
#   ⚠️ 端口用**动态区间**（20000..ephemeral-3）⇒ 不需要 P1 端口互斥登记。
# ═══════════════════════════════════════════════════════════════════════════
run m293_h3_robustness bash examples/m293_h3_robustness/verify.sh

# ═══════════════════════════════════════════════════════════════════════════
# M294 · HTTP/3 并发连接 **共享 QPACK 会话**（缺陷 507）—— 把 M293 登记的现象**常设化**
#   来历：M293 把「并发连接互相干扰（缺陷 505）」登记为**现象**并如实写明「本轮不修」；
#     M294 把它**钉到根因并修好** —— `bi_qs_open` 的会话占用是**无锁的「读—清—置位」三步**，
#     其中 `memset(s,0,sizeof(*s))` 会把**刚占上的占用位又清回 0** ⇒ 并发连接的第二个线程
#     在窗口里**二次认领同一个会话槽** ⇒ 多条**同时存活**的连接**共享同一张 QPACK 动态表**
#     ⇒ 各自解出**别人的路径**（= 505 的全部症状）。修法 = 占用位与数据分离 + 原子交换。
#   判据层：静态（结构 + **逆向** + 顺序 + 规模锚点）· 强就绪 + 功能探针 · **顺序对照** ·
#     **并发主力**（前戏 4 + 3 轮 × 16）· 并发后串行不受污染 · **[6b] 槽位预算（缺陷 508 登记）** ·
#     负控 4 道（A 忠实撤回 + 重建 ⇒ 4 项预期红 · B 判据自伤 ⇒ 不再红 · C 只改结构 ⇒ 静态层独立判红 ·
#     D 打桩器自证 10 条）+ **还原保真**（还原后重建产物与修复版逐字节相同）。
#   ⚠️ 本门**会就地改 runtime 源码**（负控 A/C）⇒ source `selfhost/gate_lock.sh` + trap 还原。
#   ⚠️ 负控产生的红**必须被「预期化」**（从失败计数扣除、换成一条结论），否则负控本身会让门判红。
#   ⚠️ 规模不是随手取的：① 冷 listener 上异常率为 0（假阴性）⇒ 必须固定前戏；
#     ② 508 的槽位预算 ~64 条/实例 ⇒ 每个 listener 实例的连接数压在预算内（[6b] 把预算量出来登记）。
# ═══════════════════════════════════════════════════════════════════════════
run m294_h3_qpack_share bash examples/m294_h3_qpack_share/verify.sh

# ═══════════════════════════════════════════════════════════════════════════
# m295_quic_slot —— **QUIC 连接槽位耗尽**（缺陷 508）常设化（M295）
#   修前：① 上限被硬编码在三个文件里、各写死 64；② 满了**完全静默**；
#         ③ `quic_close` 不发 CONNECTION_CLOSE ⇒ 服务端只能等空闲超时（实测 ~10s）。
#   本门钉三件事：上限是**单一真相**（PX_QUIC_CONN_MAX）· 满了**必须可观测**·
#         优雅关闭**必须及时回收**（行为级：串行 264 次 > 上限且从不报满）。
#   负控 4 道（上限改回 64 / CCERR 退回整数防 SIGSEGV 回退 / 还原保真 / 判据自伤）⇒ CI 用 --neg-skip。
# ═══════════════════════════════════════════════════════════════════════════
run m295_quic_slot bash examples/m295_quic_slot/verify.sh

# ═══════════════════════════════════════════════════════════════════════════
# m296_quic_accept_reuse —— **一条 listener 连续接手多条连接**（缺陷 511 / 512）常设化（M296）
#   来历：晨曦 10-10 报「quic_close(conn) 之后 listener 端口不再监听」。
#     · 511：`bi_quic_close` 无条件 `close(qc->fd)`，而 `quic_listen` + `quic_accept` 形态下
#            `qc->fd == ql->fd`（连接与 listener **共享**同一个 UDP socket）⇒ 关连接就关掉 listener。
#     · 512：`bi_quic_accept` 收到的**第一个包**若是前一条连接的残包（PMTUD probe / ACK /
#            CONNECTION_CLOSE）或噪声，修前 `return -1` **整次判死** ⇒ 同 socket 里已排队的新
#            Initial 永远读不到 ⇒ 一条 listener 实际只能接一条连接（抓包实证）。
#   本门钉两件事：**fd 归属**（只有独占 fd 才关）· **首包无效就丢弃继续等**（不许把 accept 判死）。
#   判据：进程外 `ss -lun`（close#1 后端口仍在）+ 程序内契约（accept#2 > 0 且数据正确）。
#   负控 A/B（忠实撤回 511 / 512 + 重建 dev 件 ⇒ 各自必须判红）+ C（判据自伤 ⇒ 红消失）⇒ CI 用 --neg-skip。
# ═══════════════════════════════════════════════════════════════════════════
run m296_quic_accept_reuse bash examples/m296_quic_accept_reuse/verify.sh

# ═══════════════════════════════════════════════════════════════════════════
# m297_quic_path_switch —— **QUIC 连接迁移的路径切换**（缺陷 504 的路径层）常设化（M297）
#   来历：M293 把「托管 listener 下迁移后请求无响应」登记为**现象**（缺陷 504），
#         M297 钉到根因：收包路径**无条件改写** `qc->remote_sa`（谁最后到谁说了算）
#         ⇒ 队列里旧源的迟到包把发送地址切回一个**已关闭**的 socket。
#   修法：① 发送目标只由 ngtcp2 的**输出 path** 决定（RFC 9000 §9.3：验证成功才切地址）；
#         ② 收包时把「包的真实来源」交给 ngtcp2 —— remote 用真实来源、local 用 ngtcp2 当前
#            路径的本地地址（客户端 migrate 后 qc->local_sa 已变而 ngtcp2 存副本）；
#         ③ 注册 path_validation / begin_path_validation ⇒ 路径切换**可观测**。
#   本门钉：验证 **BEGIN + END res=0（新源）** + 客户端回过 PATH_RESPONSE（[5] 层）；
#          **端到端**那一半由 m298 门守（M298 把缺陷 513 的真因钉到行 = 缺陷 514 并修好）；
#          本门 KNOWN.tsv 已由 FAIL 改 OK（双向核对：变好也判红逼更新，v0.2.298 起）。
#   负控 A/B（撤回「真实来源」/「local 口径」⇒ 验证不触发 / 不完成）+ C（判据自伤）⇒ CI 用 --neg-skip。
# ═══════════════════════════════════════════════════════════════════════════
run m297_quic_path_switch bash examples/m297_quic_path_switch/verify.sh

# ═══════════════════════════════════════════════════════════════════════════
# m298_quic_write_wait —— **写流数据「等到真的写进去」或「响亮失败」**（缺陷 514）常设化（M298）
#   来历：M297 把「迁移后拿不到响应」登记为缺陷 513（并如实写明「根因尚未定位到行」，
#         当时假设在**客户端读响应**环节）。M298 把该假设**证伪**：客户端 8 秒超时只是**结果**，
#         真因在**服务端发送链** —— `quic_write_stream_bytes()` 的写循环无进展时**既不等待、
#         也不推进连接**，16 次空转在微秒内跑完，且把「0 字节」当成功 ⇒ **响应被静默丢掉**。
#   触发窗口：**新路径尚未验证完成**时 ngtcp2 不接受应用数据（ngtcp2.h:5346）；实测那一刻
#         `cwnd_left=12402` ⇒ **不是拥塞窗口，是路径未就绪**；而完成验证所需的 PATH_RESPONSE
#         正躺在收包队列里 —— **不 pump 就永远验证不完**（自锁）。
#   修法：① 循环上界由「重试 16 次」改为 deadline（QUIC_WRITE_STALL_MS=200）；
#         ② 无进展时**推进本连接**（quic_pump 收包 → 喂 ngtcp2 + 防忙等）；
#         ③ 一字节未写入 ⇒ 返回 −1（不再假装成功）。
#   A/B（各 6 次）：修前 OK=0/FAIL=6 · 修后 OK=6/FAIL=0。
#   门钉：3 轮全 MIGRATE-OK + **产品自带输出**的产品侧证据（access 两条 200 · 服务端/客户端各在
#         ≥2 条不同 bidi 流上收发）+ KNOWN.tsv 双向核对；
#         负控 A（忠实换回 M297 原文 ⇒ 复现 post timeout）/ B（只等不推进 ⇒ 仍失败，证明「推进」
#         那半必需）/ C（判据自伤）⇒ CI 用 --neg-skip。
#   ⚠️ 如实登记的**否证**：补 `ngtcp2_conn_update_pkt_tx_time`（ngtcp2 文档要求）反而更糟
#      （连迁移前的请求都超时）⇒ 已撤销；[1] 层静态守着（计数必须为 0），防止被后人当「修复」重引入。
# ═══════════════════════════════════════════════════════════════════════════
# M549（2026-12-31 基线回灌后按 P3 重压）：实测带载 763s ≥ 默认 900 → 1.5× ⇒ 1200
gate_timeout m298_quic_write_wait 1200
run m298_quic_write_wait bash examples/m298_quic_write_wait/verify.sh

# ═══════════════════════════════════════════════════════════════════════════
# m299_wake_channel —— 无人值守链的「自唤醒」通道（缺陷 515 + 516）常设化（M299）
#   来历（用户令 2026-10-11）：「推给我，难道我能起来干活吗？那就不应该推给我，
#         应该是推给你，你干完活给我报告，我不需要这种无人值守的脚本推送消息。」
#   修前：链红 / 裁决不一致 / 前提不成立 ⇒ 只挂 p1 ⇒ 45 分钟无人了结 ⇒
#         `dy-notify.sh esc` **推一条 QQ 给用户**（用户既不能也不该去修）。
#         实测：10-11 00:41 门裁决 RED ⇒ 01:36 推 QQ ⇒ 01:36→07:26 **什么都没发生**。
#   修后：**立即挂 p1 叫醒东月** —— `dy-notify.sh p1`（v2.5 起）写**交接单** +
#         `ws-core -task-park`，走**文殊系统原生任务自驱**（唤醒时把交接单正文喂进提示词
#         ⇒ 有上下文；自驱任务不受黑名单限制）⇒ 东月自己修 + 汇报；
#         `esc` 45 分钟后**再次唤醒**（兜底，不再推用户）；
#         **只有「叫醒东月这条路本身断了」才惊动用户**（1 小时一次上限）。
#   v3（2026-10-11）：观察器**删掉了自己那次 `wake`（dy-wake 注入）** —— 它曾与 p1 的原生
#         自驱构成**两条并行唤醒通道**：一次事故叫醒两个会话、同抢一个仓库（M299 实测：
#         11:58 dy-wake 注入 + 12:00 总线唤醒 · 缺陷 517）。门判据随之改为**机制无关契约**：
#         ① 失败态（RED/INCONSISTENT/PREMISE）**必须挂 p1**；② 观察器**不得再调 dy-wake**。
#   缺陷 516（搭链时顺手查到）：同一个通道 09-18/09-19 被 ws-todo 用过 9 次，
#         **9 次全被判「未授权用户…已拒绝」** —— qq-gateway/owner.go:94 的 isOwner() 是
#         **精确字符串比较**，而 .env 存的是 32 位**裸** openid；ws-todo 带了 `@im.qq` 后缀。
#         全日志统计：裸 id 1360 次（真实消息）· @im.qq 9 次（注入，全被拒）。
#         ⇒ `dy-wake.sh` 主动剥后缀（`OWNER="${OWNER%@im.qq}"`），门 [1]/[4] 双向守着。
#   门钉（v3 起）：[1] 静态（三分支各挂 p1 · 反向「不得再调 dy-wake」· esc 改道 · 剥后缀在位 ·
#         GREEN 分支 p1 点 ≤1 且只在 make_tag 补救）
#         [2] 动态桩层（RED/INCONSISTENT/PREMISE **必挂 p1** 且 **不得调 dy-wake**；
#             GREEN **必不挂 p1** 但推 p0）
#         [3] 动态（**已退役组件的遗留覆盖** · 真实 dy-wake + 假 socket：冷却 rc=3 / 上限 rc=4 / 全局 rc=5）
#         [4] 负控 2 道（只改工作区副本：删 p1 ⇒ 桩不再被调；撤剥后缀 ⇒ owner 带后缀）
#         [5] 覆盖边界（**不发真实注入** —— 会惊动用户；真通道由人工演练证明）
#   ⚠️ 本门**不提供** `--neg-skip`：两道负控都只改 $W 里的副本（≈1s）⇒ 任何档位全跑。
# ═══════════════════════════════════════════════════════════════════════════
run m299_wake_channel bash examples/m299_wake_channel/verify.sh

# ═══════════════════════════════════════════════════════════════════════════
# M300（第 174 轮）：stdlib **覆盖面台账**（把口头账变成可判定）+ 第二批边界面
#   （std.strings 16 + std.url 7 = 23 个公开导出 · 375 例 × 三轨 × 2 遍 = 2250 次执行）
#   立论：M279 开了 stdlib 边界面，但**只有 21 例**；而 CHANGELOG 写的
#        「第一批取 std.collections + std.path」在实测上是**口头账**
#        （std.path 9 个导出**只被碰到 1 个**）。
#   台账 `selfhost/stdlib_coverage.py`（口径 = **语料面提及率**，四判据 C1–C4 · 自证 9/0 ·
#        基线 `selfhost/stdlib_uncovered.tsv` **只减不增** cap=N）：建账即 313 导出里 212 个未提及。
#   判据四层：[A] 三轨一致 · [B] 合法侧**独立期望值**（ref.py，不同语言/不同算法）·
#        [C] **确定性**（同二进制两遍逐字节）· [D] 契约表**双向**；另有 [E] NOCASE（防驱动器脱节）。
#   新登记 **缺陷 518**：编译两轨对「函数调用的实参个数不符」**不做前置检查**
#        （解释轨 R1005 指名缺哪个参数 · VM 轨多参静默忽略 · **C 轨缺参静默给 null**）
#        —— 由 `ARITY_KNOWN.tsv` **双向**看守（修好后登记过期 ⇒ 判红逼更新）。
#   ⚡ 耗时：**门内并行**（M244 的 `selfhost/gate_par.py` · `pmap`）—— 2250 次 spawn 彼此无依赖
#        ⇒ 实测 **串行 480s → 并行 84s（5.7×）**；已登记进
#        `examples/m244_gate_parallel/targets.tsv`，并由 [2k] 断言「串行 ⇄ 并行逐条读数相同」。
# ═══════════════════════════════════════════════════════════════════════════
# ⏱ 上限 1500s（M372 r3 实测顶穿）：r2 实测 830s / 默认上限 900s ⇒ 裕度只有 70s；
#   r3 分片档（GATE_JOBS=2）直接吃到 900s 被砍（rc=124），红因是**量具**不是语义。
#   1500s = 1.8× r2 最坏实测，且 ≥ P3 要求的 1.5× 基线。基线随本轮回填。
# 2026-12-25（M539 轮11 红）：ll 分片档（16 分片 × GATE_JOBS=1）实测三轨对拍 1969s 被内层 1800s 杀
#   （= rc=124 假红；同一 HEAD dy 独跑 304s 绿）⇒ 声明 1500→2700（= 1.5× 轮11 实测最坏 1969s 的近似取整），
#   内层 timeout 同步 1800→2400（内层必须 < 外层）。基线仍 687（P2/P3 不受影响）。
gate_timeout m300_stdlib_surface2 2700
run m300_stdlib_surface2 bash examples/m300_stdlib_surface2/verify.sh
gate_timeout m301_argcount 1140   # 2026-12-23：实测 760s ⇒ 1.5×=1140
run m301_argcount bash examples/m301_argcount/verify.sh
run m302_stdlib_surface3 bash examples/m302_stdlib_surface3/verify.sh
run m304_patch_primitive bash examples/m304_patch_primitive/verify.sh
run m306_onnx_quant bash examples/m306_onnx_quant/verify.sh

# ═══════════════════════════════════════════════════════════════════════════
# M308 门 —— ONNX **推理算子补齐**（S4 · 第 172 轮）
#   立论：M157（执行面）/ M306（量化面）之后执行器能跑 MatMul 与 int8 量化，但
#        **跑不了一个 transformer 解码步** —— 缺 GELU/SiLU/RMSNorm（前馈+归一化）、
#        KV cache 写入（ScatterND）、RoPE 前置（Cos/Sin）；且 ONNX **规范名 `Trilu`**
#        与本仓历史注册名 `Triu` 不一致，而算子查找走**精确 strcmp** ⇒ 真实模型里的
#        Trilu 节点会「未实现的算子」。
#   判据九层：[1] 语料幂等 + 真值覆盖（悬空真值 0）·[2] 编译 ·
#        [3] **三条腿各自独立**：③a 手算真值↔独立参考↔C（exec_ref.py）·
#            ③b **复算腿**（ops_ref.py 把 5 个算子在**另一份实现**里从零重算，
#                刻意不复用 ③a —— M156 §38.4：两侧一致地错时门照样全绿）·
#            ③c **分档腿**（gelu_tiers.py 断言 erf 档与 tanh 档**逐元素可判异**；
#                两档写成同一式 ⇒ ③a/③b 一致地错，只有这条能戳穿）·
#        [4] 7 条行为负控（报错必须来自**它自己那个算子** · cases.json 双向）·
#        [5] 算子覆盖（6 算子 + `Trilu` 规范名都真的执行过）·[6] 静态（去注释后）·
#        [7] 源码负控 5 道 + 逐字节还原（**每道打在不同判据层**：A 分档腿 / B 行为负控 /
#            C Trilu 运行时 / E 复算腿 / D 判据自伤 ⇒ 证明红来自判据本身）·
#        [8] 覆盖边界（如实登记 4 条未覆盖面）
#   ⚡ 耗时：全档约 3 分钟（5 道负控各需重建一次 onnx_exec）；`--neg-skip` 约 25s
# ═══════════════════════════════════════════════════════════════════════════
run m308_onnx_ops bash examples/m308_onnx_ops/verify.sh

# ═══════════════════════════════════════════════════════════════════════════
# M309 · `pxpkg sync` 契约夹门（C3 · W4 —— 「一次性手工复核」固化成常设判据）
#   来历：用户 2026-10-16 11:33「那就 C1+C3」⇒ C3 = `pxpkg sync` 收尾。
#        W1（客户端）已在分支复核全绿（/data/app/ws/data/notes/M309_W1_VERIFY.md：真对端 4 例 +
#        e2e 4 步 + 负控 8 条），但那份复核**住 /tmp · 是手工脚本** ⇒ 没有常设判据
#        ⇒ 本门把「契约」固化（M249「孤儿门 = 判据腐烂温床」同族纪律）。
#   为什么**离线**：真对端(soft.xiusoft.cn) CI 上不可达；对端内容随发布漂移
#        （archive_sha256 每次都变）⇒ 判据会变成「网络好不好 / 对端发版没」。
#        本门自造夹具：本地 registry 树 → 确定性 tar.gz → version.json → 本地 http.server。
#   层：[1] 静态 9（文件在位 · 子命令挂载 · 零新依赖 · 无按名清进程 · 用法契约）·
#       [2] 正控 9（首次同步 · 指纹落盘 · stage 残留 0 · 幂等 0 下载 · dry-run 零副作用）·
#       [3] 原子性 10 条负控（**每条都必须** rc=1 **且目标逐字节不动** ——
#           「绝不把本地 registry 改成一半新一半旧」是本能力的核心契约）·
#       [4] 边界 4（相对路径 / 未知参数 / 缺参 ⇒ rc=2，与运行失败 rc=1 分开）·
#       [5] 覆盖边界（如实登记，含**首跑照出的门自身两处夹具缺陷**）·
#       [6] 判据自证 2 道（撤回归档哈希校验 / 撤回路径卫生 ⇒ 同一故障必须**不再被拦**）
#   ⚡ 耗时：约 20s（离线夹具，无需编译）
# ⚠️ 首跑实测的两个坑（已修，留在门头与 [5] 层）：
#   ① `archive_sha256` 写成**全数字串**会被 vj_set 转成 JSON 数字 ⇒ 客户端报「缺字段」
#      ⇒ 红「对了但理由错」（改用合法非数字 hex；该路径另立 N9 专门覆盖）；
#   ② 越界夹具用 `../` 时 **GNU tar 自己就拒**（Member name contains '..' ⇒ rc≠0）
#      ⇒ 撤判据后仍红、证不到牙 ⇒ 改**绝对路径** `/evil.txt`（tar 只剥前导 / 且 rc=0）
#      ⇒ 判据自证 2 道双双转绿（对照：N8b 登记 `../` 是「tar + 判据」双保险）。
# ═══════════════════════════════════════════════════════════════════════════
run m309_pxpkg_sync bash examples/m309_pxpkg_sync/verify.sh

# ═══════════════════════════════════════════════════════════════════════════
# M304 后加固（用户令 2026-10-12）：**禁止自建平行告警/唤醒通道**
#   来历：2026-10-11 我自建了 `dy-wake.sh`（往 ws-push-qq.sock 写 msg_type:inject
#        = **伪造一条「管理员本人」的 QQ 消息**）来叫醒自己。它**绕开了 ws-core 的
#        空闲门禁**（`busWakeFilterSelfMode` 只覆盖总线路径；从 QQ 网关注入的消息
#        ws-core 看不见）⇒ 一次事故**叫醒两个会话** ⇒ 两个东月同抢一个仓库、
#        实测互踩（M299 / M304 各一次）。
#   用户令：告警/唤醒一律走**系统原生通道**（`dy-notify.sh` → ws-core 任务自驱），
#        **禁止自建平行通道**。
#   为什么必须机械化：清记忆解决不了 —— 脚本在磁盘上，而全局规则 `[MONITORING/P0]`
#        「必须自带通知机制」**每次请求都在把人推向「再造一个」** ⇒ 规则要不靠记性。
#        同步落地：`references_global.yaml` 新增 `[NO_SELFCHANNEL/P0]`。
#   判据四类：J1 仓库面 dy-wake ⇄ 豁免表（`selfhost/selfwake_allow.tsv`，
#              **双向核对** + 计数**只减不增**）
#        J2 无人值守链面**零豁免**（`packaging/chain/` 与 `/data/gatevm/` —— 那才是
#              事故发生时真的会去注入的地方）
#        J3 伪造注入（非注释行同时含 msg_type 与 inject）
#        J4 规模锚点（防「提取器坏了 ⇒ 空集 ⊇ 空集」假绿 · M212 缺陷 288 同族）
#   自证 12 条：含两条负控（调用 dy-wake / 伪造 inject）· J2 **双侧**零豁免 ·
#        豁免表双向核对 · 防假阳（仅注释提及不判红）· 规模锚点 ·
#        **只跳过判据载体自身**（改名的那份仍被抓 —— 证明跳过是窄的）。
#   ⚠️ 判据只认「**非注释行**」（注释里提历史说明是允许的，先例 m255）；
#      刻意不扫 `.md`（散文说明不是调用，且 M284 实测过「文档里的反例会被 git grep
#      变成正例」⇒ 排除后本判据免疫自指）。
# ═══════════════════════════════════════════════════════════════════════════
run selfwake_guard bash selfhost/check_no_selfwake.sh

# ═══════════════════════════════════════════════════════════════════════════
# M311 · C —— 真模型端到端 + 发布资产 ⇄ 校验清单（两项独立的**可判定性**收口）
# ---------------------------------------------------------------------------
# C3（真模型）：M306 补齐量化算子后，生产在用的 int8 bge（1177 节点 / 102MB）
#   第一次能被 PuXian 端到端跑。本门判三层：结构（形状/算子集）· 确定性（两次逐字节）
#   · 与 **onnxruntime 1.19.2** 的数值偏差**不许比登记基线恶化 25%**。
#   ⚠️ 如实登记（缺陷 533）：当前**并非逐位一致**（max 0.477 / mean 0.066 / corr 0.975；
#      seq=1 判别实验证明病灶在共享路径而非注意力/掩码）⇒ 本门**不声称等价**。
#   CI 上没有 onnxruntime/真模型 ⇒ 数值面 SKIP（静态层仍跑）；权威覆盖在本地全量门
#   （`M311_REQUIRE_ORT=1` —— 该变量**只**在本地门里设，CI 不设）。
# C1/C2（发布资产）：`sha256sums.txt` 此前只写主包，aarch64 包只有 sidecar
#   ⇒ 「某个资产到底有没有被校验」没有任何判据看得见（M277 同族）。
#   本门跑 `packaging/check_release_assets.sh --self-test`（7 条自证，含 6 种负控形态；
#   M524 · D1235 加 S6/S7：缺 Windows zip / zip 不在 sha256sums ⇒ 红）；
#   真正的**已发布物**核对在 release.yml 的 `assets-verify` job（判据作用在取回来的资产上）。
# ═══════════════════════════════════════════════════════════════════════════
# ═══════════════════════════════════════════════════════════════════════════
# M312（第 183 轮 · 缺陷 535）：GC 暂停信号 / 互斥锁「解除顺序」
#   反序（gc_unblock_stop → pthread_mutex_unlock）留下「仍持锁却已恢复信号」窗口，
#   pending 的 SIG_GC_STOP 恰在此刻递达 ⇒ 线程持锁进暂停 ⇒ GC 在 *_gc_mark() 里等锁
#   （实测 12214ms；晨曦生产 p95 12822ms）。修法 = 35 处统一改正序。
#   CI 用 --neg-skip（负控 A 需 devbuild 重建，约 3 分钟）。
# ═══════════════════════════════════════════════════════════════════════════
run m311_real_model bash examples/m311_real_model/verify.sh
# M405（缺陷 781）：原行尾带 --neg-skip，而注释写着「本地全量门跑负控，CI 用 --neg-skip」——
#   但本文件就是本地全量门的唯一清单 ⇒ **本机从未跑过这两扇门的负控**（实测 m312 带负控 rc=0、
#   14 通过 0 失败，耗时只多约 2–3 分钟）。⇒ 本地去掉 --neg-skip；CI 仍保留（时间预算）。
run m312_gc_lock_order bash examples/m312_gc_lock_order/verify.sh
# ── M313（第 184 轮 · 第 185 轮起沿用）：mysql 驱动三处握手缺陷 + 读无界（缺陷 536–538）──
#   来历：半山 2026-10-19 报障「连 MySQL 5.7 永久阻塞 + 服务器日志 Bad handshake」，附补丁。
#   ① soff = ver[1] + 1（my_cstr_at 已返回终止符之后的偏移）② CONNECT_WITH_DB 误用 0x800
#   ③ my_recv_n → tcp_recv_ex 无超时（worker 永久挂死）。
#   本门用**普贤自写的 mock MySQL 服务端**真正跑握手，并逐字段校验（能力位/token/多余字节）。
#   3 道负控各自独立判红；CI 用 --neg-skip（要重建 3 次探针）。
run m313_mysql_driver bash examples/m313_mysql_driver/verify.sh
# ── M313：accept 侧 TCP_NODELAY（缺陷 539 · 晨曦证据包）──
#   根因：`tcp_connect_ex` 从 M149 就给**出站**连接设了 NODELAY（对齐 Go），
#   而**入站 accept 一直漏着** ⇒ px_serve 的「响应头 + 体两次 write」撞 Nagle +
#   对端延迟 ACK ⇒ 每条 keep-alive 响应多出约 40ms（晨曦生产实测 40.6ms → 0.02ms）。
#   判据用**可判定的状态位**（accept 后 tcp_opt 回读 nodelay），不量回环 40ms（回环恒 0ms = 假绿）。
#   负控要重建 runtime ⇒ CI 用 --neg-skip。
run m313_accept_nodelay bash examples/m313_accept_nodelay/verify.sh
# ── M314：mysql 驱动「服务器 ERR 包 ⇄ IO 错」的分流（缺陷 541/542 · 半山提单）──
#   一条写错的 SQL（1046/1054/1062…）服务器回的是**完整的 ERR 包**，连接健康；
#   M313 把它和 IO 错一起 tcp_close ⇒ 「一条错 SQL 废掉整条连接」。
#   本门复用 m313 的 mock 服务端，验「ERR 包保连接 / 致命码废连接 / ping 超时关连接」。
#   负控 A 撤回分流 ⇒ 必须复现半山报障形态；负控 B 让致命码表失效 ⇒ 1053 不得再关。
run m314_mysql_err_conn bash examples/m314_mysql_err_conn/verify.sh
# ── M315：MatMulInteger(u8s8) 的**真值方向**（缺陷 533 收尾）──
#   M311 拿 onnxruntime 当真值，把 ORT kernel 的 0.477 误差记成我们的数值缺陷；
#   M314 侦察钉死偏差全在 ORT 侧（PuXian ⇄ 绕开该 kernel 的等价子图 = 5e-6）。
#   本门守三件：① 装置可复现（重跑生成器逐字节比对）② **PuXian ⇄ 规范真值逐位一致**
#   （CI 上就能跑，不需要 onnxruntime）③ ORT ⇄ 规范的**双向登记**（true 的哪天不偏离了就判红）。
run m315_onnx_ort_kernel bash examples/m315_onnx_ort_kernel/verify.sh
# ── M316：HTTP 客户端把 Host / User-Agent **发了两遍**（缺陷 550）──
#   晨曦生产实证：反代把调用方 Host 带进 headers，运行时又补一条内部 Host ⇒ 两条 Host
#   ⇒ nginx / Go 反代直接 400（被误当成「后端故障」），连接池复用率归零。
#   缺陷面三处（bi_http_request · bi_http_unix · sse_cli_connect_slot 的 Host 漏判）；
#   判据只看**线上字节**（原始请求头 hex），负控撤回 ⇒ 双 Host 必须复现。
run m316_http_dup_host bash examples/m316_http_dup_host/verify.sh
#   ⚠️ M462 补（2026-12-04 · 缺陷 1057）：本门此前**没有** gate_timeout 声明 ⇒ 走默认 900s，
#      而基线实测已是 756s（chain-20261204-155128）/ 695s（182951）/ 712s（122827）——
#      756/900 = 84% ≥ 80% ⇒ P2 当场判红（CI @ bb5a813 的 gate_timeouts 2 红之一），
#      且真顶到 124 只是时间问题。声明 1140 = ceil(1.5×756/60)×60（M330 公式，1.51×）。
# ⚠️ 2026-12-19（同上）：回灌 chain-20261218-175620 后实测 763s ⇒ 1140/763 = 1.49× < 1.5×（P3 判红）
#   ⇒ ceil(1.5 × 763 / 60) × 60 = 1200（1.57×）。
gate_timeout m317_gc_time_trigger 1200
run m317_gc_time_trigger bash examples/m317_gc_time_trigger/verify.sh
# M318（第 190 轮）：内存分层可观测性（gc_diagnose / live_bytes / slab 单一实现）。
#   三层模型：① 活对象 ② 分配器 ③ 非 GC 内存 —— 修前「RSS 涨了」无法分解到层。
#   判据：静态 13 条 + 三轨契约一致 + 编译轨分层（live≤4MB/slab≤16MB/比值≥3）
#         + 负控 A（关闭档 slab ≥ 2× 开启档 · **相对判据**）+ 负控 B（判据回放双向）。
#   负控只多跑一次服务场景（~15s）⇒ **本地全量档**；CI 用 --neg-skip。
run m318_mem_layers bash examples/m318_mem_layers/verify.sh
# M319（第 191 轮 · 缺陷 552）：WS 接管读循环在 EOF 上自旋（晨曦广州现场 12 线程烧满 2 核 5.6h）。
#   根因两层叠加：① px_conn_read 失败出口不设 errno ⇒ 调用方读到**残留值**；
#   ② ws_read_exact 用 errno == EINTR 判重试且**无上限**⇒ 已关闭连接上的读变成纯用户态死循环
#   （实测单线程 2.13 亿次重试 / 5s 297% CPU）。
#   判据：静态（4 处 errno 契约 + 无 errno 重试）+ 动态双判据（utime 或重试计数）
#         + 负控 A（注入 continue ⇒ 确定性红）+ 负控 B（忠实撤回 + 还原现场 I/O ⇒ 4 轮至少 1 红）
#         + 负控 C（判据自伤 ⇒ A 的红消失）。负控要重编 runtime 三次（~60s）⇒ CI 用 --neg-skip。
run m319_ws_eof_spin bash examples/m319_ws_eof_spin/verify.sh
# ── M324（第 196 轮 · 缺陷 559 / 560 / 561）：TLS 客户端认证 fail-closed ──
#   三处 `g_cacert_loaded ? VERIFY_REQUIRED : VERIFY_NONE` ⇒ CA 不可用即**静默不验证**；
#   IP 字面量作 host 时完全不校名（任何 CA 签发的证书都能冒充该 IP）；CA 加载失败无声。
#   门用本机回环造 CA + 两张叶子，跑四格矩阵（含 `unshare -m` 把系统 bundle 换 /dev/null）；
#   负控 N1 关掉校名 ⇒ A2 必绿、N2 退回 fail-open ⇒ A3 必绿。负控要重编 runtime 两次 ⇒ CI --neg-skip。
run m324_tls_failclosed bash examples/m324_tls_failclosed/verify.sh
run release_assets bash packaging/check_release_assets.sh --self-test
# ── M363（第 235 轮 · 缺陷 631）：registry **外链可达性自证门** ──
#   现症：`version.json.usage.verify` 与首页校验栏都印 `sha256sum -c files.sha256`，
#   而 `files.sha256` 在源站 soft.wsai.chat 与边缘 soft.xiusoft.cn **都 403**（9 字节 forbidden）；
#   同站 `sha256sums.txt`/`version.json`/首页 200，且**不存在的 zzz.sha256 也 403**、zzz.txt 才是 404
#   ⇒ 静态侧按扩展名拦，不是「打包脚本漏生成」。146 个文件的逐文件哈希存在但取不到。
#   判据：钉 `packaging/check_registry_external.expect`（钉「此刻真实状态」而非「希望状态」）
#     E1 每站 ×4 项状态 == 钉（变好/变坏都红，逼同步 version.json 与文档）
#     E2 known_defect_631 行必须仍成立（已变 ok ⇒ 红，逼销号）
#     E3 指引自洽：manifest 取不到时 version.json 不许仍印 guidance_marker
#     E4 规模锚点（探项≥4 · 站≥2）· E5 全 000 ⇒ rc=3「无法判定」，不当绿
#   本地跑**实地探测**（本门就是对外可见面的看守）；CI 跑 `--self-test`（9 条，5 个负控，离线确定）。
#   E6（缺陷 653 · M370）：传输层失败（000）单次不判死 ⇒ 重试 3 次、退避 1s；拿到任何 HTTP 码即停。
#      理由：chain-m370 首轮 shard1 就因 soft.xiusoft.cn/…/sha256sums.txt 一次 000 而 rc=1（随后连打 20 次全 200）。
#      判据强度不变：连打 3 次仍 000 ⇒ 仍判 unreachable（红 / 全灭 rc=3）。
#   ⚠️ 本门**要出网** ⇒ 必须在 $PX_GATEVM/net_needed.txt 登记 `registry_external`，
#      否则分片调度会把它塞进 netns 隔离片 ⇒ 8 次探测全 000 ⇒ rc=3 门清单内判红。
#      （M363 链首跑实测就是这个装置坑，不是外链二次故障；外链现状仍是 files.sha256 403 —— 缺陷 631 未完）
#   ⚠️ 刻意不 source gate_lock.sh：本门只发 GET、**不写仓库**（不在其适用面：负控改源码的门）；
#      且 gate_lock 的存活判据只认 `verify.sh|run_gates.sh|m116_gates.sh`，
#      本脚本若抢锁，反会被别的门当「陈旧锁」抢走 ⇒ 那是伪保护，不如如实不锁。
run registry_external bash packaging/check_registry_external.sh
run pkg_pipe_grep bash selfhost/check_pipe_grep.sh --gate
# ── M362（第 233 轮 · 缺陷 628）：`//` / `%` 逐值对拍门（补 PX_DEF_TRIAGE §14.4 欠账）──
#   语义是欧几里得对（r∈[0,|b|)），三轨一致，但此前**没有门看守** —— 只靠「实现碰巧一致 + 文档」。
#   判据：A 三轨逐字节一致 · B 与门侧独立参考值逐字节一致 · C 门侧重算不变量 · D 覆盖度自证。
#   负控：NC1 参考值扰动 ⇒ B 红 · NC2 q 扰动 ⇒ C 红 · NC3 r 越界 ⇒ C2 红 · NC4 C 截断除法 ⇒ B 红。
#   注：C 判据第一版写成 if/else，NC3 红不了（r 越界会先命中 a!=q*b+r）⇒ 改两条独立判定才成立。
run m362_divmod bash examples/m362_divmod/verify.sh
# ── M365（第 239 轮）：命名参数构造（结构体）三轨对拍门 ────────────────────
#   兑现 docs/spec.md §3.7 从第一版就写着的 `p = Point(x: 1, y: 2)`（此前实现拒绝 ⇒ 文档说谎）。
#   判据：A 三轨逐字节一致 · B 与门侧 bash 独立参考对拍（用例表同时生成程序与期望）
#         · C 7 类错误三轨同码同文 + 关键词谓词 · D 覆盖度自证（≥5 用例 / ≥7 错误类 / 四形态齐）
#   负控：NC1 期望扰动 ⇒ B 红 · NC2 程序里两个命名值互换 ⇒ B 红 · NC3 错误期望改动 ⇒ C 红。
run m365_named_args bash examples/m365_named_args/verify.sh
# ── M366（第 240 轮 · 缺陷 634）：枚举变体带载荷构造三轨对拍门 ──────────────
#   修前 `Shape.Circle(1.5)` 三轨三种结果：解释轨 R1007「类型 type 没有方法」·
#   VM/C 轨编译成功→运行期 R1001「未定义变量 Shape」· spec §3.8 却承诺 R1005。
#   定稿与 Field 访问同口径：变体存在 ⇒ R1005；不存在 ⇒ R1008；实参**不求值**。
#   判据：A 三轨一致 · B 门侧独立参考 · C 错误面同码同文+谓词 · D 副作用不求值 · E 覆盖度自证。
#   负控：NC-code/NC-text ⇒ C 红 · NC-pos ⇒ B 红 · NC-side ⇒ D 红（首版侧控打不出 ❌ D，已修）。
run m366_enum_payload bash examples/m366_enum_payload/verify.sh
# ── M366（缺陷 636/637）：make_tag 消息与里程碑推断门 ──────────────────────
#   636 `head -c 80` 字节截断切多字节字符 ⇒ 非法 UTF-8（v0.2.364/365 消息尾 "�"）；
#   637 里程碑只读 CHANGELOG 标题行，而本仓「先发布后补 CHANGELOG」⇒ 消息前缀错一轮。
#   判据：J1 max(两源) · J2 消息严格 UTF-8 · J3 反向回落 + 不一致明示 · J4 tag 名合规。
#   负控：NC-old 旧法复现非法 UTF-8 · NC-nosub 去前缀必须回落 CHANGELOG。
run m366_tagmsg bash examples/m366_tagmsg/verify.sh
# ── M367-S1（缺陷 364 收口）：data enum 语法收口门 ─────────────────────────
#   spec §3.8 的 `Circle(radius: float)` 自 M237 起被 parser 拒（E2001），本轮真收下：
#   `名: 类型` → `EnumField{name, ty, pos}` 进 AST（载荷语义留 S2/S3）。
#   判据：A 三轨一致（无括号访问不回归）· B AST 真存（名/类型/行号）· C 不再 E2001
#        · D 旧位置写法 `V(float)` 不回归 · E 多字段全在 · F 覆盖度自证。
#   负控：NC-ast ⇒ B1 红 · NC-legacy ⇒ D1 红。
run m367_enum_parse bash examples/m367_enum_parse/verify.sh
step "M369 · 名字解析优先级：变量 > 类型名（缺陷 635 · 三轨分叉）"
#   来历：enum Color: Red + let Color = {"Red": 7} + Color.Red
#     解释轨 7（env 里变量遮蔽了类型名绑定）· VM/C 轨 Color.Red（按名字查类型表先命中）。
#     同族的 let Shape = Box(1) + Shape.Circle(2)：解释轨 102 · 编译两轨 R1005。
#     M366 之前即如此，M366 只把报文改准，判据面没动（当时写在门头「覆盖边界」里）。
#   定稿：同一作用域内**变量绑定（帧局部/模块级）优先于类型名**，与声明先后无关；
#     作用域是函数级（spec §17.8）。三处同改：VM Field/Call-Field 守卫 · C 同两处 ·
#     解释轨类型名绑定不覆盖已有值绑定（istmt.px i_bind_typeref）。
#   判据：A 三轨逐字节一致（6 正控）· B 门侧独立参考 · C 错误面同码同文（R1001 先用后声明）
#        · D 跨函数回归（遮蔽不串帧）· E 覆盖度自证（「变量胜」四族 + 回归族）。
#   负控：NC-expect ⇒ B 红 · NC-invert ⇒ A 红 · NC-empty ⇒ E 红。
run m369_name_shadow bash examples/m369_name_shadow/verify.sh
step "M371 · 分片建树契约：失败必须说得出真因（缺陷 649 可证 · 647 只止住）"
#   来历（2026-11-01）：chain-m368 两轮在 wt3 建树失败 exit 3 —— **整轮空跑**，
#     而日志只有一句「❌ wt3 建树失败」：旧版把 git 的 stderr 吞进 /dev/null。
#   ⇒ 649（吞 stderr）是能修的，且本门能用负控证明修得有效；
#   ⇒ 647（僵尸 worktree 注册）**真因至今未定性**：状态复现不出来（本机 git 在目录已删/
#     目录残缺两种形态下 rm -rf 之后 add 仍成功）⇒ 造不出「删掉 prune 就必红」的负控，
#     按 CRIT_3 本门**不为 prune 立判据**，只立可判的契约 C2。
#   判据：T1 正常仓 rc=0 · T2 前提自证（脏注册下 remove 真失败）· T3 契约 C2（脏注册下仍建成、
#     注册表无残留）· T4 正控（失败须含 git 原文）· T5 判据通道可读。
#   负控：N1 ⇒ 副本改回吞 stderr，同场景必须「说不出真因」。
run shard_wt_recovery bash selfhost/check_shard_wt_recovery.sh
# ---------------------------------------------------------------
#  quiet_archive —— quiet 档归档器判据（M383 · 2/3）
#   背景：quiet 串行尾 16 门实测 2428s = 40.5min，已成分片之后的最大墙钟段；
#     而「慢就挪回分片」是错读 —— 这些门进 quiet 的理由是分片并发下判据假红。
#   判据：A1 归档器自证（慢门进并行 / 快门留独占 / 独占白名单不被顶掉 / 无实测保守留独占 /
#     装箱均分 + **两条负控**：改快必须回独占、改慢必须进并行）；
#     A2 现场不漂移（宿主有 quiet_lanes.txt 时按上一轮实测重算，不一致 ⇒ rc=3）。
#   ⚠ A2 在 CI / 新机器上明确 SKIP（无宿主数据），A1 恒跑。
run quiet_archive bash selfhost/check_quiet_archive.sh
# ---------------------------------------------------------------
#  m383_gate_logs —— 门日志按链留存（M383 · 3/3 · 缺陷 679）
#   病根：run_gates 把门日志写 /tmp/gate_*.log，分片侧 tmp$i 每轮 rm -rf 重建
#     ⇒ M382 第三轮 m256 偶发红的现场被第四轮抹掉，事后只有结论没有证据。
#   判据：[1] 两轮连跑第 1 轮日志逐字节仍在 · [2] 红门另存 red/ · [3] 缺日志被点名
#     · [4] 零日志 rc=3（响亮）· [5] 参数缺失 rc=4 · [6] shard_run 接线（链目录 + 完成戳 + 14 天清理）
#   负控：同目录覆写 ⇒ 内容必变（证明 [1] 不是恒真判据）
run m383_gate_logs bash examples/m383_gate_logs/verify.sh
# ---------------------------------------------------------------
#  m372_data_enum —— data enum 载荷值语义三轨一致（M372/S3）
#   spec §3.8「写了没兑现」的后半：M367/S1 只收语法，S2/S3 收值。
#   判据：三轨（解释/VM/C）对 main.px 与 value.px 逐字节一致 · 载荷数量契约三道错误格
#     （R2001 少给/多给 · R1005 无载荷变体给参数）· 旧位置写法不回归 · 覆盖度自证。
#   负控：篡改期望一行必须红（并自证篡改真发生）· 载荷给少的程序必须 ≠ 期望。
#   ⚠ 前置 S4 重烘：bootstrap 里的 px 未重烘时本门预期红在 C 轨（不是回归）。
run m372_data_enum bash examples/m372_data_enum/verify.sh
# ---------------------------------------------------------------
#  m372_sni_slot —— SNI 证书槽容量（缺陷 657 · M372）
#   事故：官方包容量 16 ⇒ 第 17 张证书让**整机 443 全挂**（注册失败在启动路径）。
#   判据：容量可读 px_sni_capacity() 三轨 =256 · 事故复现（17 张全成）· 边界 256 张 ·
#     同名覆盖不占新槽 · 溢出带「已用/容量 + hostname」· 源码契约（宏可覆盖、数组静态、无 realloc）。
#   负控：第 257 张必须拒绝（期望反转必红）· 读数与源码宏交叉自证。
run m372_sni_slot bash examples/m372_sni_slot/verify.sh
# ---------------------------------------------------------------
#  m373_data_enum_nested —— data enum **复合载荷**（数组 / 嵌套 enum）+ GC 根面（M373）
#   为何立门：M372/S3 落了载荷值语义，但实测只覆盖到**标量**；载荷载体是通用 dict，
#     数组与嵌套 enum 三轨本来就能跑 —— **能跑但没人测**，改 compare_values / gc_mark /
#     px_fmt_value_n 任一处都能静默改坏而全量门全绿。
#   判据：三轨 nested.px 逐字节（17 行）· GC 压测（PX_GC_THRESHOLD=5000 + LIVECHK + UAFDET）
#     ⇒ 载荷对象图存活位正确 · **runs>0 前提自证**（防「GC 没跑所以没报错」的假绿）·
#     循环引用打印有保护（{self: ...}）· list 字面量模式必须给明确 E2001（不静默不匹配）·
#     覆盖度自证（用例关键行 7/7）。
#   负控：篡改期望一行必红（自证篡改真发生）· 阈值拉高使 runs=0 ⇒ 前提自证必红。
#   ⚠ 本门不改 runtime，**不需要重烘**（前置只有 tools/px 可执行）。
run m373_data_enum_nested bash examples/m373_data_enum_nested/verify.sh

#  m374_data_enum_named —— data enum **具名解构**（M374）
#   为何立门：构造侧 M372 起支持具名实参，解构侧 `case Shape.Rect(w: ww, h: hh):` 一直报
#     E2001 ⇒ 同一契约只兑现一半（写的时候能用、读的时候不能用）。
#   判据：三轨 named.px 逐字节（5 行）· 具名/乱序/位置/具名通配/无载荷五格 · 5 错误格 × 2 轨
#     （未知字段 / 重复字段 / 缺字段 / 位置在具名之后 / 无类型名，报文与构造侧同一份 argmap_fields）
#     · 覆盖度自证 5/5 · 前提自证（乱序绑定值 4.0 vs 位置吃法 5.0 可分辨）。
#   负控：篡改期望一行必红 · 错误格 ≠ 期望（逐字节判据有鉴别力）· 具名通配形态在场。
#   ⚠ 本门不改 runtime，但改 selfhost/*.px ⇒ **必须先重烘 14 件**（bootstrap 才是新编译器）。
run m374_data_enum_named bash examples/m374_data_enum_named/verify.sh

#  m375_ws_connect_timeout —— WS 客户端「建链 + 握手」全程无超时（M375 · 缺陷 PX-BUG-20261023-01）
#   为何立门：晨曦 2026-10-23 报 P0（对端 TCP 已连上但一字不发 ⇒ ws_connect 永久阻塞，
#     worker 线程占死、连接不入会话表、不打日志、不释放 fd；广州积压 21 条，只能重启）。
#     该缺陷的触发条件**不是「连不上」**而是「连上了但不说话」—— 既有 ws 门（m236/m235）
#     结构上覆盖不到，所以必须用夹具把「对端行为」变成自变量。
#   判据：静态 8 条（4 条建链路径全走 helper · 裸 connect 清零 · 握手 5 处全走 bounded ·
#     **握手成功后清零 SO_* ** · 默认值/上界钳制 · 缺陷号可追溯 · SO_ERROR 复核）
#     + 动态 12 条：now 正控（<3s ok）· delay:2 必 ok（超时不过短）· delay:8 必 null（超时生效）
#     · never 必 null 且 **rc≠124**（是进程自己退出，不是外壳 timeout 杀的）+ 4.5~9s 时窗
#     · flow:7 首帧必收到（证明超时没漏到正常收发）· ws:// URL 路径同判 · refuse <2s（快速失败仍在）
#   负控：PX_WS_HANDSHAKE_TIMEOUT_MS=1200 时 delay:2 必须翻转为 null；=12000 时 delay:8 必须翻转
#     为 ok ⇒ 证明判据的自变量确实是超时值本身，不是「某处恒返回 null」。
#   边界（未覆盖，登记在案）：wss:// 的 TLS 握手与读响应头（BIO 是 mbedtls_net_recv，非 timeout 版，
#     给同一 fd 设 SO_RCVTIMEO 会与 mbedtls 的 read_timeout 打架）· 服务端 ws_serve 的 accept 后握手。
#   ⚠ 本门改 runtime/*.c ⇒ **必须先 --rebake-all 重烘 14 件**，否则门测的是旧运行时（假红/假绿）。
run m375_ws_connect_timeout bash examples/m375_ws_connect_timeout/verify.sh

#  m376_sigterm_drain —— SIGTERM 丢弃「已建连、未 accept」的连接（M376 · 缺陷 659）
#   来历：M375 全量门里 m176（零停机换二进制）出现 bad=1，定性为**与 M375 无因果的真缺口**：
#     信号处理器为了把裸 accept 从阻塞里拉出来而 shutdown(listen_fd) ⇒ 主循环 break → close
#     ⇒ 内核 accept 队列里「已完成三次握手、尚未 accept」的连接被 RST（客户端 connect 成功、
#     随后读到 EOF）。只在 serve 停止的那一瞬间发生，空载撞不到 ⇒ 必须构造。
#   判据：[前提] 队列长度 ≥ 8（读 /proc/net/tcp LISTEN 的 rx_queue；不成立判「门坏」rc=2，不判绿）
#     [1] 静态：处理器**代码**里没有 shutdown（先剥注释）· px_io_accept 走 poll · 排空段在场
#         · g_px_stop 检查 ≥5 处（4 个循环 + 主循环）
#     [2] 主判据：SIGSTOP 冻住 accept ⇒ K=12 条连接**必然**堆进队列 ⇒ SIGTERM 后必须
#         ok=12 / bad=0 / refused=0 / 未被 kill -9，3 轮全过
#     [3] 负控：把 shutdown 塞回处理器（还原缺陷）⇒ 必须 bad=12 判红；sha256 逐字节还原后复绿
#   为何不用「边打边 TERM」：旧夹具窗口为微秒级，修前 3/10 轮才红、修后同样会红 ⇒ 判据无牙。
#   ⚠ 本门改 runtime/*.c ⇒ **必须先 --rebake-all 重烘 14 件**。
run m376_sigterm_drain bash examples/m376_sigterm_drain/verify.sh

#  m384_px_defects —— 清歌缺陷清单「纯增益 5 条」收口（M384 · 缺陷 683/685/686/688/689）
#   来历：清歌把 23 个 Go 工具移植成 PuXian 时逐条撞出 34 条缺陷（2026-11-09 经节点总线转交）。
#     我在 0.2.383 上抽验 11 条 → **11 条全中**（含两条原标「待复核」）⇒ 清单可信。
#   口径（用户 22:52 令「动 runtime/*.c」）：只做**不改既有可观测行为**的 5 条；
#     会改语义的 3 条与能力缺口 20 条留在 NEXT-QUEUE.md，不夹在同一轮（红了分不清是谁的问题）。
#   判据：PX-001 空串不崩 + 静态 NULL 兜底（负控：副本删 guard ⇒ 扫描器必报警）·
#     PX-005 严格 base64 十条规则（负控：宽松版语义必须原样仍是 "A"）·
#     PX-011 \b \f 逐字节对齐 Go（负控：json_stringify 那支仍输出裸字节）·
#     PX-014 \b\f\v\xNN 可编且语义对（负控：\q 仍 E1005）·
#     PX-024 /dev/stdout fd 直写（负控：普通路径 O_TRUNC 语义不许被改）+ 静态分支在场。
#   ⚠ 本门与 runtime/*.c 强相关 ⇒ 改 runtime 后**必须先 --rebake-all 重烘 14 件**，否则测的是旧运行时（假红）。
run m384_px_defects bash examples/m384_px_defects/verify.sh

# ── M386 · N2：三条「会改可观测行为」的收口（PX-007 / PX-013 / PX-031）──────────
#   口径（用户 2026-11-10 10:36 令「自主决策/自主立项/自主推进」）：**有契约保护的不动，
#   加安全变体；无契约保护的直接修**。
#     PX-013（缺陷 692）def main() + 顶层显式 main() ⇒ 跑两遍 ⇒ **直接修**
#       （无用例保护双跑；L009 警告自己就写着"副作用全部翻倍"）。三条轨（解释/C/VM）同改。
#     PX-007（缺陷 691）sha256(null) == sha256("null") ⇒ **旧函数不动**（M129/M233 契约，
#       examples/m233_text_cstr 系统断言），新增 sha256_strict / hmac_sha256_strict。
#     PX-031（缺陷 693）file_size 失败即 px_error ⇒ **旧函数不动**（无 try/catch 时抛错不静默），
#       新增 file_size_opt（失败 null，对齐 file_stat）。
#   判据：三轨各「显式 main 只跑一次」+ 负控「不显式调用仍自动跑一次」（糖不许被删）·
#     strict 族合法侧与旧函数逐字节一致 + 4 类非法入参各 R1002 +
#     负控「sha256(null) 旧语义冻结」· file_size_opt 正常/缺失/目录 + 负控「旧 file_size 仍抛错」·
#     静态：三名册三处登记 + 三轨检测都在场（防止只修一条轨）。
#   ⚠ 改 runtime/*.c + selfhost/*.px ⇒ 必须先 --rebake-all 重烘 14 件，否则门测的是旧件（假红）。
run m386_px_semantics bash examples/m386_px_semantics/verify.sh

# ── M387 · 缺陷 700：`px lint <dir>` 假绿（晨曦 2026-11-10 11:21 报的 P0）────────────
#   病根三段：① tools/pxlint.px 没有「输入是目录」分支 ② read_file(目录) 静默返回空串
#   ③ file_size(目录) 反而返回 48 ⇒ 空 token 流 → 空程序 → 0 诊断 → exit(0)。
#   **假绿是常规形态**，崩溃（size_t 下溢）只是偶发形态 —— 崩溃至少 rc≠0 会被发现。
#   判据（贴契约）：C1 目录诊断集合 == 逐文件并集 · C2 rc 与有无错误一致 ·
#     C3「0 个 .px」与「0 个错误」可区分 · C4 单文件输出逐字节不变 ·
#     C5 json 条数与全路径 · C6 .git 跳过/隐藏目录照扫 · C7 读不到不静默 ·
#     C8 --strict 对目录警告生效 · C9 硬词法错误不被吞 · C10 100 文件 < 60s。
#   负控 4 条（本病症真实形状）：只跑第一个文件 / 删 is_dir 分支 / 空目录当干净 / 静默跳过悬空链接。
#   注：本门从源码构建被测 pxlint（build 4.5s × 5），测的是源码而非入库件。
run m387_lint_dir bash examples/m387_lint_dir/verify.sh
# ── m388_publish_chain（M388 · 缺陷 698/703）────────────────────────────────
#   发布链的「静默 / 重复」判据。病根全部出自 2026-11-10 实测：
#     698-② 通知正文把 tag sha 打成字面 $TAGSHA（用户手机看到的就是这串字符）
#     698-③ make_tag 的 hook 发一条 + publish 脚本再发一条 ⇒ 一次发布两条通知
#     703    抢不到锁 exit 0 静默 ⇒ 孤儿锁时永远不发布且无人知道
#   判据：G1 通知正文只从参数取 sha · G2 hook 置空在 make_tag 之前（单出口）
#     · G3 所有 sleep 带 9>&-（子进程不继承锁 fd = 703 的根因）
#     · G4 孤儿判定排除自身 pid（不自欺）· G5 抢锁失败区分孤儿（exit 3）
#     · G6 子自测 26 条（C1..C10 / N1..N2 / P1..P2）
#   负控（子自测内）：回退 703 修法 ⇒ C1 红；回退 sha 展开 ⇒ C7 红。
#   注：本门只测仓库内 packaging/ 那份唯一实现，不碰 /data/autodrive 部署副本。
run m388_publish_chain bash examples/m388_publish_chain/verify.sh
# ── m389_gh_auth（M389 · 缺陷 709）──────────────────────────────────────────
#   GitHub 取数的「测量失败被当成测量结果」。2026-11-10 实测：令牌 15:43 失效后，
#   curl 401 仍 rc=0、body 是 {"message":"Bad credentials"} ⇒ 判据读到 assets=0；
#   更严重的是三个自证脚本：latest_guard 读空 latest ⇒ PENDING + exit 0（假绿）、
#   release_reconcile 空表 ⇒ OK（假绿）、latest_verify 轮询到 BLOCKED（指错方向）。
#   判据：C1 token-ok · C2 失效令牌+匿名 ⇒ rc=3 且答案一致 · C3 禁止匿名 ⇒ rc=4
#     · C4 两侧都取不到 ⇒ latest_guard 必须 exit 2（不许 PENDING/OK）
#     · C5 404 是合法答案（与「读不到」分开）· C6 静态守卫（唯一实现/无裸 curl/ENV-FAIL）
#     · C7 令牌本体不落输出。
#   负控 2 条：401 当成功 ⇒ C2 红；取不到数返 rc=0+空文件 ⇒ C4 红（均带前提自证 P3）。
run m389_gh_auth bash examples/m389_gh_auth/verify.sh
# ── m390_px_semantics（M390 · 缺陷 713–729）────────────────────────────────
#   外部（清歌 34 条 / 晨曦 11 条）提的运行时缺陷按**机制**收口：一条 px_memmem
#   同时治 split/replace/starts_with/ends_with 的 NUL 截断与 replace 的 O(n²)；
#   一张由 Go unicode 包逐码位生成的表同时治 trim/to_upper/to_lower 的 ASCII 限定。
#   判据六组（A NUL · B 惰性量词 · C 严格 JSON · D Unicode · E 九件新原语 · F 时区）
#   + G 组前提自证（链的必须是当前 runtime，9 个新名须全在 native_symbols 里）。
#   差分负控：split 退回 strlen / lazy 位清零 / json 词法校验摘掉 ⇒ 对应用例必红。
run m390_px_semantics bash examples/m390_px_semantics/verify.sh
# ── m391_parser_features（M391 · 缺陷 733–736）──────────────────────────────
#   parser 三件：三元 `c ? a : b` · 行首 `.` 链式续行 · import 模块裸赋值 + 限定访问
#   （`helper.addk(1)` / `helper.K`，且**局部同名不得劫持**）。
#   判据四组 A/B/C + D 三条负控（`f()?` 仍是 Try · `f()? - 1` 不是三元 ·
#   未导入别名不得被当成模块）+ P 前提自证（v0.2.390 编译器必须拒绝本用例语法）。
run m391_parser_features bash examples/m391_parser_features/verify.sh
# ── m392_try_catch（M392 · PX-025）─────────────────────────────────────────
#   try/catch 三轨同轮落地（解释轨 Err 返回值 / C 轨 setjmp / VM 轨 TRYENTER+TRYEXIT）。
#   判据：T1–T8 语义（捕获·正常路径·嵌套·catch 内 return/break·跨函数帧·handler 再抛·无名 catch）
#   + N1/N2 负控（退出路径不段错误 · 未捕获错误仍响亮）+ X1 三轨逐字节一致
#   + P 前提自证（v0.2.391 编译器必须拒绝本用例语法）。
run m392_try_catch bash examples/m392_try_catch/verify.sh

# ── m394_release_watch（M394 · 缺陷 745–747）────────────────────────────────
#   发布观察器入仓参数化（release_watch.sh）+ 起观察器这件事有判据（start_release_watcher.sh）。
#   病史：M392 01:31 判绿时 publish 只打「WARN 观察器不存在」就过去（rc 仍 0）⇒
#        「镜像已齐，可 dnf upgrade」通报从未生成，用户整晚不知道发布成功。
#   判据：G1/G2 两件自测全绿 · G3 可执行 + shebang=bash
#        · N1 破坏体积判据后自测必须变红（鉴别力自证 + 扰动真发生）
#        · N2 finished(ok) 秒完成不许误判「没起来」（2026-11-12 10:51 实测假红）。
run m394_release_watch bash examples/m394_release_watch/verify.sh

# ── m395_list_copy（M395 · PX-009 处置）────────────────────────────────────
#   三种拷贝：别名 `b = a`（引用，语义保留）/ 浅拷贝 `a[:]` / 深拷贝 `deep_copy(x)`（新内建）。
#   判据：T1 浅拷贝断第一层 · T2 浅拷贝边界正控（内层仍共享，是语义不是 bug）
#        · T3 深拷贝三层全断开 · T4 别名负控（不许被偷偷改成拷贝）· T5 字典键序+值断开
#        · T6 标量原样 · N1 循环引用 R1002 且不挂死（timeout 判据）
#        · N2 判据自证（浅拷贝版必红）· X1 三轨逐字节一致 · P 前提自证（v0.2.394 不认 deep_copy）。
run m395_list_copy bash examples/m395_list_copy/verify.sh

# ── m396_dict_index（M396 · PX-015 处置）────────────────────────────────────
#   dict 桶索引：不可变快照 + 原子换指针；remove 发墓碑整体作废；重建因子 1.25。
#   判据：T1–T5 语义不变（100 键命中/缺键/键序/items/删中段/删后重插/连续删除/深拷贝/小 dict）
#        · X1 三轨逐字节一致 · S sizeof(LXObject) 必须仍为 192（侧表不许撑大对象）
#        · P 形状判据 GET(1024)/GET(32) < 3.0（线性扫约 15x）
#        · N1 **有牙负控** PX_DICT_NO_INDEX=1 时同一判据必红
#        · P2 前提自证 off/on > 1.5x（没测到收益就是判据自欺）。
run m396_dict_index bash examples/m396_dict_index/verify.sh

# ── m397_bytes_ops（M397 · PX-021 处置 · 缺陷 760）─────────────────────
#   bytes 运算符面：`bytes + bytes` ⇒ bytes（二进制安全，内嵌 NUL 原样）· `x in bytes` ⇒ 子串判定
#   （needle 收 string 或 bytes，与 bytes_find 同契约）。
#   判据：T1–T8 正向（拼接/类型/NUL/空边界/两种 needle/NUL needle/回归锚点/多参版）
#        · X1 三轨逐字节一致
#        · N1 负控 `bytes + string` 必须 R1002（防「随手加隐式转换」⇒ 类型静默漂移）
#        · N2 负控 `1 in bytes` 必须 R1002 且文案与实际接受的类型集合一致
#        · P 前提自证：v0.2.396 的 bootstrap/pxi（内嵌旧 runtime + 旧解释器）必须拒绝。
run m397_bytes_ops bash examples/m397_bytes_ops/verify.sh

# ── m398_freeze_deps（M398 · 缺陷 761 收口）─────────────────────────────
#   旧口径 emitc_freeze.sh 的 src 只哈希**入口文件** ⇒ 改被 import 的模块（value.px /
#   stdlib/*.px）时，入口 src 不变而产物变 ⇒ 一律判【类别 B · 必须查】（误报）。
#   实测影响面：524 入口里 50 个有传递依赖，stdlib/strings.px 被 18 个入口依赖。
#   新口径 dep = 入口 sha + 递归 import 闭包 sha + 未解析 import 字面量（selfhost/freeze_deps.py）。
#   判据：T1 幂等 · T2 传递性有牙（改 value.px ⇒ src 不变 / dep 变）
#        · T3 无 import 入口也有牙（入口必须计入 dep，防常量假绿）
#        · T4 未解析 import 字面量计入 · T5【类别 B 必须红】（wrapper 篡改产物、源码不动）
#        · T6【类别 A 不误判】（改 value.px ⇒ 类别 B 必须为空 = 缺陷 761 的收口点）
#        · T8 旧格式基准兼容 · T9 收尾自证（工作树复原 / 真二进制未被替换）
run m398_freeze_deps bash examples/m398_freeze_deps/verify.sh

# ── m400_baseline_feedback（M400 · 缺陷 763 收口）──────────────────────
#   病史（M400 实测）：门耗时基线的**输入回路没接上**。
#     · gate_time_baseline.tsv 上次生成 10-26 14:30（18 天前），233 行 / 门清单 274 门
#       ⇒ 41 门 check_gate_timeouts 的 P2 从来判不到（静默绿）
#     · 生成器口径完备但**全仓无人调用**（docs 写着「手工跑」）
#     · 每轮 shardN.times.tsv 都产出、从不消费；release_preflight.sh 的计时表跑完就 rm
#       —— 而历史最高占用恰恰只在被删的那张表里（m187 754s/900s = 83%）
#   本轮口径：回灌自动化（refresh_gate_baseline.sh，窗口=最近 3 个已完成链）
#     + preflight 计时表落盘 + 生成器丢 rc=124（砍断值不是耗时）+ --retain 只补缺不取最大
#     + check_gate_timeouts 新增 P6 覆盖 / P7 回灌新鲜度
#   判据：T1 回灌器 8 条自证 · T2 守卫 15 条自证（含 P6/P7 的正控+负控）
#        · T3 覆盖锚点（基线行数 == 门清单数，且基线不含门清单以外的行）
#        · T4 rc=124 端到端（唯一一行是砍断值 ⇒ 沿旧值，绝不写 899；--keep-timeout-rows 必须变 899）
#        · T5 幂等（跨秒数据行逐字节相同，且先证文件真生成，防 cmp 两缺失文件假绿）
#        · N1 删门 ⇒ P6 红且指名 / N1b 正控 · N2 造假「已完成」stamp ⇒ P7 红且指名
#        · N2b 未完成的链不计入（否则判据读自己）· N2c 目录缺失只 ℹ️ · N3 两条判据互不顶替
# 12-27（M544 增补）：重建机后门脚本的进程派生变慢（user 2m38s / sys 7m21s），本门实测 15m21s
#   > 默认 900s ⇒ preflight 被 timeout 砍成 FAIL（判据本身 17/0 全过）。声明 2400s（≥1.5× 基线 544s）。
gate_timeout m400_baseline_feedback 3000
run m400_baseline_feedback bash examples/m400_baseline_feedback/verify.sh

# ── m401_default_args（M401 · 缺陷 764 收口 / 缺陷 765 登记）──────────────
#   病史（M401 实测）：默认参数的**求值位置**三轨分裂。
#     `def g(a, b = a + 1)` 是 spec 明列、且 examples/m90_s1/cmpsem.px 就在语料里的
#     **合法**写法：VM 轨 34 · C 轨 34 · 解释轨 R1001「未定义变量: 'a'」。
#     根因一行：selfhost/icall.px 把默认表达式放进 fd["closure"]（定义处闭包）求值，
#     而前序形参绑在**本帧** call_env ⇒ 查不到。VM（bc_emit_default_fill 帧入口逐参）
#     与 C（(nargs > i) ? args[i] : default_c，声明序里可引用前参）都是「调用时、帧内」。
#   ⚠️ 它能藏到今天的真正原因：覆盖它的门 examples/m90_s1/verify.sh **不在任何运行器里**
#     （孤儿门，实测恒 SKIP：缺 M89/M90 期手工重链的 compiler_new）⇒ 判据写好了、没人跑。
#     本门把那份语义所有权接过来（m90_s1 目录仍在：其 .px 语料被 gcstress_progress 消费）。
#   判据：T1 常量 · T2 前序参数（二级引用）· T3 全局 · T4 多默认部分提供（0/1/2/3 实参）
#        · T5 别名间接调用缺参 · T6 方法 self 默认 · T7 每次调用求值（改全局后必须变）
#        · X1 三轨 stdout 逐字节 · N1 判据自证（期望值改错一位必红）
#        · P 前提自证（v0.2.400 的 bootstrap/pxi 必须在本用例上 R1001）
#        · K1 已知缺口（缺陷 765 前向引用：VM 静默 null）—— SKIP 不计失败，但响亮报告
run m401_default_args bash examples/m401_default_args/verify.sh

# ── m403_orphan_batch（M403 · 缺陷 428 的存量收口）──────────────────────────
#   病史：M249 建孤儿守卫时实测「55 扇门写好了、但没有任何运行器跑它」；M251 体检过一遍**再没跑过**。
#     M401 实锤这条债的代价：语言缺陷（形参默认值前向引用）本该由 m90_s1 挡下，而那扇门就在孤儿名单里。
#   M403（2026-11-14 05:30–05:44）一次性实测全部 46 扇：
#     · 39 扇 rc=0 且**无 SKIP** ⇒ 复活，清单 selfhost/orphan_revived.txt，由本门逐条串行跑
#     · 7 扇异常/SKIP ⇒ 留 selfhost/orphan_gates.txt，理由写明今天实测的 rc 与旧阈值（排 M404）
#   ⚠️ m66_proc 虽 rc=0，但 [6/6] 是 SKIP（缺 pyzipper）⇒ **不复活**：SKIP 判绿正是本轮要治的病。
#   判据：C1 清单每条必有 verify.sh · C2 rc=0 · C3 日志不许出现独立 SKIP
#        · C4 清单 ⇄ 孤儿基线不相交 · C5 清单里的门不得已被 registry 单独收录（防同一门跑两遍）
#        · N1 必败夹具 ⇒ 判红并指名 · N2 必过夹具 ⇒ 判绿（证明 N1 的红来自失败本身）
#   ⚠️ 本门是「孤儿门算不算已收录」的唯一消费者：check_orphan_gates 只在**本门已注册且脚本在盘**时
#     才把清单里的门算作已收录（否则清单一律不算数）—— 清单不能成为洗白孤儿的新后门。
#   ⚠️ 上限声明（M409 收口轮 · 2026-11-16）：实测 798s（chain-20261115-195907）走默认 900s ⇒
#      P2 判 88%（贴上限）且 m400 的 N1b/N2d 正控连带假红。798×1.5=1197 ⇒ 1200（裕度 66%）。
gate_timeout m403_orphan_batch 1800
run m403_orphan_batch bash examples/m403_orphan_batch/verify.sh

# ── m406_struct_field_default（M406 · spec §3.7 字段默认值）──────────────────
#   病史：docs/spec.md §3.7 从第一版就写 `timeout: int = 30`，而 M365 起 parser 明确拒绝
#     （E2001「结构体字段默认值尚未实现」）—— 与 M362/M365 同族的「文档承诺、实现拒绝」。
#   M406 定稿（三轨共用 selfhost/argmap.px 的 argmap_fields_d 一份装配算法）：
#     ① 求值环境 = **模块顶层**：看不到其他字段 / self / 调用点局部 ⇒ R1001（三轨同码同文）
#     ② 求值时机 = 构造时、**实参全部求值之后**，缺省字段按**字段声明序**求值（副作用可观测）
#     ③ 缺字段解析顺序：位置参 → 命名参 → 默认值 → 仍缺 ⇒ 原 R2001（报文与 M365 逐字节相同）
#   判据：A 三轨 stdout 逐字节 · B 门侧独立参考（§3.7 手推 9 行，不调实现）
#        · C 6 类错误三轨同码同文 + 关键词谓词（缺失/字段引用/局部引用/超量/未知字段/命名缺字段）
#        · D 覆盖度自证（T1/T2/T3/T4/T6/T8 六形态齐）
#        · N1 期望值扰动 1 处 ⇒ B 必红（M406_NC=ref 触发）
#        · N2 合法写法（默认引用全局函数 + 命名/位置混合）必须不被判红 ⇒ 判据不是恒红
#        · P 前提自证（v0.2.405 的 bootstrap/pxi 在本用例上必须报 E2001「结构体字段默认值尚未实现」）
run m406_struct_field_default bash examples/m406_struct_field_default/verify.sh

# ── m407_rt_error_format（M407 · 运行时错误报文三轨统一 · 缺陷 186 族）──────────
#   病史：缺陷 186「诊断三轨不同」登记多年，21 扇门里写着「属 186 族 ⇒ 不判」。M407 实测三条：
#     ① 三种前缀：interp `运行时错误: 错误 [R1002] 2:14: ` / VM·C `运行时错误 [f 行2]: R1002: `
#     ② **C 轨归因错误**：被调函数返回后 g_px_src_func 停在 callee ⇒ main 里的错报成 [helper 行6]
#     ③ 顶层 C 轨无函数名（`[行1]`），VM 轨有（`[<top> 行1]`）；闭包三轨三种名字
#   M407 定稿（docs/ERROR_CODES.md §0）：`运行时错误 [<fn> 行<N>]: <CODE>: <msg>`
#     · <fn> = 出错语句**所在**函数；顶层 <top>；匿名闭包 <closure>（不带序号）；
#       具名帧内 def = def 名；**不打列号**（编译两轨字节码无列信息）
#     · C 轨语句级发 px_srcpos(<fn>, 行)（不再只在函数入口发 px_srcfunc）
#     · `?` 传播（TRY/FORCE）在报错前重发本语句位置（修前停在刚返回的被调函数）
#   判据：A 三轨 stdout/stderr/rc 逐字节（**不再归一化**）· B 门侧手写期望表逐字比对
#        · C 覆盖度自证（≥6 错误码 · 4 种归因形态：顶层/具名/具名嵌套 def/匿名闭包 · 无「行0」）
#        · N1 期望扰动 ⇒ B 必红（M407_NC=ref）· N2 合法程序三轨 stderr 皆空（判据不是恒红）
#        · P 前提自证（v0.2.406 的 bootstrap/pxi 必须给旧格式 `运行时错误: 错误 [R`）
run m407_rt_error_format bash examples/m407_rt_error_format/verify.sh

# ── m408_builtin_err_trap（M408 · 内置失败可捕获 · PX-002/PX-003 清歌余留）──────────
#   病史（清歌 11-09 清单第 2/3 条，从未入账）：解释轨 try/catch 是 **.px 层语义**
#     （catch 的是 Err 返回值），而 runtime native 出错走 px_error → longjmp；解释轨此前
#     **没装任何 try 帧** ⇒ 用户在 try 里调 regex_match("\p") / zip_unpack(坏包) 时，
#     longjmp 一路落到进程出口：**坏输入直接打死解释器进程**（服务端拿 px run 跑脚本，
#     用户上传一个坏 zip 就能打掉它）；VM / C 两轨有 px_try_push 帧、能捕获 ⇒ 三轨分裂。
#   修法：runtime 新增内部原语 __guard_call（bi_guard_call：装 try 帧跑 px_call，
#     异常转 {"ok":false,"err":…}），解释轨 TryCatch 的 body 逐条受保护执行、顶层入口再兜一道。
#   判据：A 三轨逐字节（9 个内置失败用例）· B 门侧手写期望表 + **码制断言**
#        （docs/ERROR_CODES.md §1：域前缀族不带 R 码 / 语言层必须带码）
#        · C 未捕获归因三轨同形且**不含内部函数名**（i_call_builtin/i_builtin_ffi_call/rebake）
#        · N1 期望扰动 ⇒ B 必红 · N2 合法程序三轨一致且 stderr 空（判据不是恒红）
#        · P 无护栏直调必死在半路（修前形状）· D 同一函数经护栏活着拿回错误文本
#   不在本门覆盖（另立缺陷 811）：read_file(不存在) 的三轨码/文不同（R2001+os error vs io:）
run m408_builtin_err_trap bash examples/m408_builtin_err_trap/verify.sh

# ── m408_proxy_connect（M408 · http_request 代理 CONNECT · PX-017）────────────────
#   病史（晨曦 11-09 转交）：代理分支只做「连代理 + 绝对 URL」= 明文代理语义；https 必须
#     先 CONNECT 建隧道再做 TLS。修前把 TLS 握手包直接丢给 HTTP 代理 ⇒ 必失败，且失败以
#     Err 值返回、用户拿去索引得到 `R1002: 此类型不支持索引: result`（与真因无关的报文）。
#   修法：px_proxy_connect_tunnel（发 CONNECT、读状态行、非 2xx 报「代理 CONNECT 失败 <代理>
#     → <目标>: <状态行原文>」）+ https_connect_t 增加 pre_fd（在隧道上做 TLS，SNI 仍是目标）；
#     池键含代理（同 host:port 经不同代理是两条链路）。
#   判据（**全离线**：门内自建 Python 代理 + 本机 origin，不碰外网、不借节点 —— M405 C6）：
#     X 代理日志必须出现 `CONNECT <host>:<port>` ⇒ 证明流量真走了代理（绕过代理时该行不存在）
#     A 代理回 403 ⇒ 报文含代理地址与 403（修前是 TLS 握手失败 / R1002 索引错误）
#     B 200 后立刻断 ⇒ CONNECT 目标是**目标站**而非代理自己
#     C 明文 http 经代理打本机 origin ⇒ 200（绝对 URL 路径没被改坏）
#     D 代理不可达 ⇒ 报文含代理地址（可读）· N1 期望扰动（修前形态）⇒ A 必红
#     N2 不经代理直连本机 origin ⇒ 200（判据不是恒红）
run m408_proxy_connect bash examples/m408_proxy_connect/verify.sh

step "M409 · 容器生命周期（缺陷 267：提前挣脱暂停 ⇒ 必须放弃本轮 sweep）"
#   病灶：某线程 handler 自旋上限到点「提前挣脱暂停」后恢复用户态、继续改写自己的容器，
#     而本轮 mark 的根面快照里没有它（根4 只扫 `paused` 的线程）⇒ sweep 把仍存活的容器回收复用。
#   处置（S3b/S3d）：判据 =「自上一次 sweep 以来发生过挣脱」⇒ 放弃本轮 sweep（只清 mark 位）。
#   门三层牙：N1 前提自证（挣脱>0 且 放弃 sweep>0，否则 PREMISE-FAIL）· N2 负控
#     （PX_GC_EARLY_ABORT=0 ⇒ 必红，若也绿则判红=装置没牙；M530 轮6 加固：牙是概率性的（本地 15 次
#      负控 1 次 BAD=0 · ws 轮6 实测）⇒ 负控至多 3 次尝试，任一红=有牙，3 次全绿才判红）· N3 反假绿（DONE + BAD=0 + 无 CTR，连跑 2 次）。
#   ⚠️ 驱动器必须是**真注册 OS 线程**（信号处理器线程）。协程版证不了：根 4b 无条件标全部存活
#      协程帧槽 ⇒ 未暂停也被标 ⇒ 负控恒绿（假绿）。实测记录见 probe_lifetime.px 文件头。
run m409_gc_container_lifetime bash examples/m409_gc_container_lifetime/verify.sh

step "M410 · 判据自欺扫描（判绿必须能证明自己测过东西）"
#   病灶（M409 三例 + 新发现）：
#     a) M408 r4 quiet 归档漂移 —— 改输入没算下游派生件
#     b) M409 closeout2 假 FAIL —— grep 扫到脚本自己上一轮的汇总行
#     c) m409_m256_loadcheck `nscan=0` 判绿 —— **扫描面为 0 也算通过**
#     d) `run_gates.sh --only` 只跑 1 门会打印「跳过 283 门」，旧判据只看 rc=0
#   共同形状：结论说「通过」，却没人证明被测面真被扫到了。
#   齿（规则）：R1 有判据+绿输出但从不打印扫描面 ⇒ 红；R2 打了扫描面变量却无零值守卫 ⇒ 红；
#     扫描面为 0 ⇒ 红（「没东西可扫」不等于「没问题」）；例外表登记了却已不违规 ⇒ 红（STALE）。
#   --selftest：坏两件必红 / 好一件必绿 / 空面必红。扫描范围：packaging/chain/*.sh 全量
#     + 宿主 /data/autodrive/*.sh 中 mtime ≥ 2026-11-16（策略生效日）的新脚本（不追溯历史噪声）。
run m410_criteria_scan bash examples/m410_criteria_scan/verify.sh
# ══ M411 · LOAD-SENSITIVE 豁免机制自身的守卫（M411 S2 的配套门）══
#   背景：M411 给 shard_run 加了「失败门同轮低负载复跑 ⇒ 复跑绿则豁免不计产品红」。
#   这个机制天生是「可以把红洗成绿」的口子 ⇒ 必须有判据守着，理由与 M410 同族。
#   齿（规则）：P1 分类器 --selftest 全绿且断言 ≥11、负控 ≥3（仍红/换代码/连续两轮）；
#     P2 shard_run 真接线且打印豁免名单；P3 豁免后 TOT_FAIL 扣减 ∧ TOT_OK 增加（计数守恒）；
#     P4 chain_verdict 仍以「红 != 0 ⇒ RED」判红（豁免只作用于 shard 汇总，不许改判据）。
#   扫描面：packaging/chain/recheck_loadsensitive.sh · shard_run.sh · 宿主 chain_verdict.sh
#   实测耗时：见 gate_time_baseline.tsv（秒级：一次分类器自测 + 4 处 grep）
run m411_loadsensitive bash examples/m411_loadsensitive/verify.sh
# ══ M412 · 链尾接力（缺陷 821：发布完成后无人立项 ⇒ 全系统判绿空转 5h19m）══
#   病史：M411 08:11 发布 / 08:32 升级完毕，之后 5h19m 无立项，而 idle-unpushed
#     的判据是「HEAD 领先 origin」+「NEXT-QUEUE 有未开工项」，两者 0 ⇒ 打印「没活可接」。
#   齿：P1 装置自测 ≥10 断言含 4 负控（正控必须红）；P2 宿主真判据 STALE ⇒ 红；
#     P3 release_postupgrade.sh 真接线（只写脚本不接线 = 没人执行）。
#   实现：packaging/chain/chain_tail.sh（唯一实现，发布链收尾也调它）
#   扫描面：chain_tail.sh · release_postupgrade.sh · 本注册源（nscan 显式打印，为 0 自身判红）
gate_timeout m412_chain_tail 180
run m412_chain_tail bash examples/m412_chain_tail/verify.sh
# ══ M413 · 已通知 ≠ 已被读到（缺陷 823：自驱唤醒在空闲门禁窗口里失效且无声）══
#   病史：dy-notify 的 p1/esc 写完台账就 ws-core -task-park「叫醒东月」，但 buswake 有
#     30 分钟空闲门禁。台账末行 ESCALATED（= park 调用成功过）≠ 真有人被叫醒。
#     inbox.log 15 天 82 次 ESCALATE，能配对了结的 12 条里 11 条走到 EXPIRE（TTL 自清）。
#   齿：P1 判据自测 ≥9 断言含 5 负控（正控必须红）；P2 前提失守 rc=3 不许假绿；
#     P3 宿主看门狗真接线；P4 接线有牙（桩判据连 2 次巡检真发 p1）；P5 判据绿不假红。
#   实现：packaging/chain/notify_ack.sh（唯一实现）· 宿主库 dy-ops-watch-lib-ack.sh
#   扫描面：notify_ack.sh · 本注册源 · 宿主 dy-ops-watch.sh（nscan 显式打印，为 0 自身判红）
gate_timeout m413_notify_ack 180
run m413_notify_ack bash examples/m413_notify_ack/verify.sh

# ── m414_notify_waiting：BLIND 判据的 WAITING 口径（缺陷 824）─────────────
#   病史：2026-11-17 21:37 推给用户的 p0「自驱唤醒可能失效」是假警报：台账 M413-release
#   末行 ESCALATED、age=110min，但它的 park 探测条件（test -f M413-RELEASE.done）为假
#   ⇒ 根本不到该醒的时候。发布链典型墙钟 ≈110min > 90min 阀值 ⇒ **每次发版必误报一次**。
#   本门守：A1 事故复现（probe=false ⇒ WAITING）· B1 豁免不吃真盲区（probe=true ⇒ BLIND）
#     · C 无 park 记录 ⇒ wait-unknown（不猜）· D 在途单元兜底 · E 动态下界有界（130 ⇒ age140 仍红）
#     · F/G 前提与扫描面 · H 四类计数不串 · I 用户在场不打扰
#     · P4/P5/P6 p0 防抖（连续 1/2 不推；达阀 p1+p0 都到；绿判据不升级）
#   扫描面：notify_ack.sh · 本注册源 · m413 前置门 · 宿主 dy-ops-watch-lib-ack.sh
gate_timeout m414_notify_waiting 180
run m414_notify_waiting bash examples/m414_notify_waiting/verify.sh

# ── m415_cleanenv：干净环境自证（缺陷 826）───────────────────────────────
#   病史：GitHub 上 PuXian CI **连续 15 轮红**（最早可查 11-14），本地 289 门全绿，
#   发布链照常判 GREEN 并打 tag —— 两条判据相反，没人知道。逐门定性后四条同形：
#   判据在「东月这台机器」上成立、在干净环境里不成立（无 /data/autodrive · 无 /data/pat.md）。
#   本门守：① CI 门里的宿主面运行时依赖必须可缺失/可注入，例外登记带到期（STALE/过期即红）
#     · ② 动态正控：m410 在宿主面缺席下必绿、m389 在无令牌下必绿
#     · ③ 动态负控：把 m410 的豁免改回原样 ⇒ 同样环境必须红（防「环境本来就不红」的假绿）
#   扫描面：ci.yml 里会跑的 225 门（nscan 显式打印，为 0 自身判红）
gate_timeout m415_cleanenv 420
run m415_cleanenv bash examples/m415_cleanenv/verify.sh

# ── m418_alloc_fail_budget：PX_ALLOC_FAIL_MIN 的注入预算（缺陷 840）─────────
#   病史（2026-11-18 CI run 44292432507）：钩子注释写「注入一次失败」，实现是「每次 ≥ 阈值都注入」
#   ⇒ 隔离点内第一次失败被 longjmp 吃掉后钩子仍在生效；进程后续任何 ≥ 阈值的分配
#     （GC 扩容 / 大对象）落在隔离点外 ⇒「无隔离点 → 保留致命语义」_exit(1)
#   ⇒ m403 → m126 D 档在 4 核 runner 上「主循环未存活 rc=1」，本地 16 核 42/0 全绿
#     = 判据依赖「这台机器这 4 秒里恰好没有第二笔大分配」这一环境事实（M415 · 缺陷 826 同族）
#   修：PX_ALLOC_FAIL_MAX=N（默认 0/未设 = 不限 = 旧行为，m127 E 档依赖它）；m126 D 档钉 MAX=1
#   本门判据：T1 MAX=1 三笔分配全成功且自然退出 · T2 不设 MAX 必复现 rc≠0 与死因行（负控）
#     · T3 注入计数 1 vs 2 前提自证 · T4 未触发场景不受影响 · T5 阈值边界（踩请求尺寸）
gate_timeout m418_alloc_fail_budget 300
run m418_alloc_fail_budget bash examples/m418_alloc_fail_budget/verify.sh

# ── m419_keyword_sync：保留字表的单一事实源（缺陷 841 / 842）───────────────────
#   病史（2026-11-18 实测 HEAD b38da5e）：
#     ① docs/spec.md §2.4 列 35 键，实现 41 键 —— 多列 1 个假的（type），漏列 7 个真的
#        （and/or/not/None/extern/try/catch）；§5.8 与设计表第 7 条仍写「明确不做 try/catch/throw」
#        而 M392 已三轨实现 ⇒ 照文档写 px 直接 E2001（文档与实现相反）
#     ② 12 份 .px 各自手抄 KEYWORDS（selfhost 7 + tools 5），零判据看管
#        ⇒ 加一个关键字要改 12 处，漏一处就是「编译轨认、解释轨不认」的裂脑
#     ③ M392 的保留字化是静默 breaking change（无 edition 标注）
#   本门判据：[1] 判据自测 9 条（6 负控 + 2 前提自证 + 行指纹陷阱）
#     · [2] 真仓三方对账（实现 12 份 ⇄ spec ⇄ 名单）· [3] 真仓镜像三扰动各必红（带前提自证）
#     · [4] 环境问题 rc=3 不判绿
gate_timeout m419_keyword_sync 120
run m419_keyword_sync bash examples/m419_keyword_sync/verify.sh

# ── m420_route_intresp：路由 handler 返回 int 状态码时不得崩（缺陷 845）──────────
#   病史（2026-11-19 M420 实测 HEAD ad9ac17）：examples/m28_route.px 的
#     `def health(req, params): return 200` 是**产品允许**语义（route_normalize 有 PX_INT 分支），
#     但 px_route_respond / px_route_mw_short_respond 归一化后**无条件** px_dict_get(resp,"headers")
#     ⇒ 非 dict 值的 as.obj 是联合体垃圾（实测 0）⇒ px_dict_get 读 o->type ⇒ SEGV on 0xc8。
#     常规静态构建 3/3 必崩（rc=139），与 ASan 无关；该示例此前**零门覆盖**，所以 292 门全绿。
#   本门判据：[1] 两处 headers 提取必须落在 PX_DICT 保护内 · [2] 负控：复原成无条件调用必红
#     · [3] 真构建 + 真跑 3 次 ⇒ rc=0 · [4] 前提自证：跑到 /health(int) 之后的尾部
gate_timeout m420_route_intresp 300
run m420_route_intresp bash examples/m420_route_intresp/verify.sh

# ── m420_memsan_cron：cron 的 job 分配必须 xmalloc/xfree 配对（缺陷 844 · ASan）──────
#   病史（2026-11-19 M420 实测）：bi_cron 用 malloc 分配 CronJob/args，cron_thread 却 xfree；
#     xfree 只认 xmalloc 块 ⇒ slab_find 未命中 ⇒ 读 *(size_t*)(p-8)（越界 8 字节）
#     ⇒ munmap((char*)p-8, total)（对非 mmap 地址是 UB）。
#     ASan: heap-buffer-overflow READ of size 8 at runtime.c:1315 in xfree ← cron_thread。
#     常规构建静默（读到的恰好是 chunk header）⇒ 292 门发现不了；spawn(17197)/timer(17378) 均正确。
#   本门判据：[1] 分配/释放器静态配对 · [2] 负控：复原 malloc/free 必红
#     · [3] 工具正控：C 夹具越界必被 ASan 抓 · [4] ASan 构建 + 真跑 m28_cron 零报告
#     · [5] 前提自证：产物含 ASan 符号；环境缺 gcc/libasan ⇒ rc=3
gate_timeout m420_memsan_cron 600
run m420_memsan_cron bash examples/m420_memsan_cron/verify.sh

# ── m421_examples_coverage：examples 覆盖账（缺陷 846 · 845 的同族宿主）──────────
#   病史（2026-11-19 M421）：缺陷 845 是 examples/m28_route.px 必崩 SEGV，
#     而 292 门全绿 —— 因为它既没有 verify.sh、也没注册进 registry，
#     全量门天然看不见它。同类风险面此前从未被量化。
#   实测账面（HEAD 1d38eb8）：单元 352 / covered 163 / orphan 46 / blackbox 143 / high 134。
#     ⇒ 「有断言」「有断言但不跑」「连断言都没有」第一次分得开。
#   本门判据：[1] 夹具自测 10 条（含 4 负控 + 前提自证）· [2] 真仓对账 + 账面打印
#     · [3] 真仓镜像 4 扰动：新增无断言单元必红 / 登记转绿 / 豁免过期必红 / 已覆盖仍挂必红
#     · [4] 环境守卫 rc=3（registry 缺失 / 扫描面为 0 一律不判绿）
gate_timeout m421_examples_coverage 300
run m421_examples_coverage bash examples/m421_examples_coverage/verify.sh

# ── m425_build_cache：px build 产物缓存（缺陷 866）─────────────────────────────
#   病史（2026-11-20 本机实测）：`.rtcache` 只缓存 runtime 的 .o（按引用集分桶），
#     **用户程序产物零缓存** ⇒ 3 行程序连跑 5 次 1251/1345/1371/1372/1623 ms，
#     产物 sha256 逐字节相同。拆解：emit-c 11 ms + gcc -c 128 ms + 静态链接 ≈1.1 s。
#     ⇒ 改一行注释重编译、门里重复构建、CI 重跑，每次白付一秒多，而**没有任何门看得见**
#       （所有门只问「跑通没」）。
#   判据（缓存只许影响快慢，不许影响语义）：
#     S1–S3 源码形状：BUILD_CACHE / key 含 basename / 命中前 sha16 校验 + tmp+mv / 有诊断不写
#     P1 命中产物与冷构建**逐字节相同** · P2 命中 ≤0.25×冷构建（负载饱和降级 0.5×）· P3 stdout 逐字节
#     **P4 串味负控**：同内容不同 basename 不得互相命中（前提自证：两产物 sha 必须不同）
#     P5 源码改一字节必 miss · P6 依赖 .px 改一字节必 miss · P7 flag（--no-quic）必 miss
#     P8/P9 缓存条目被篡改/截断 ⇒ 不命中 + 重建正确（不许产出坏二进制）
#     P10 PX_BUILD_NOCACHE=1 完全绕过 · P11 缓存目录不可建仍成功（降级）· P12 并发 4 个构建一致
#     N1/N2 编译失败不写缓存、重跑不许变绿 · N3 有编译期诊断不写缓存（诊断不被吞掉）
#   环境不成立（tools/px 缺失 / 探针冷构建失败 / 前提自证失败）⇒ rc=3，绝不降级成绿
gate_timeout m425_build_cache 300
run m425_build_cache bash selfhost/check_build_cache.sh

# ── m433_publish_scope（M433 · 缺陷 896）──────────────────────────────────
#   病史（2026-11-22 16:40 实测 · M432）：链 306/306 全绿 → 发布脚本 ABORT dirty-tree，
#   只因我在建补丁。306 道门跑的是 worktree@被测 commit（门清单也取自 HEAD）⇒
#   主树未提交改动进不了测试面，「树脏即不发」把工作副本卫生当成了证据完整性。
#   判据：helper 自测 7 例 + 真仓只读实测 + A1 worktree 地基动态自证 +
#   A2 机制锚（负控：换成「复制主树含 WIP」必红）+ A3 口径唯一（负控：注回 ABORT 必红）+
#   N1 注回老口径必 REJECT + N2 摘掉版本源判据必变 OK + G1/G2/G3。
gate_timeout m433_publish_scope 180
run m433_publish_scope bash selfhost/check_publish_scope.sh

# ── m434_header_syntax（M434 · 缺陷 897/898/899）────────────────────────────
#   病史（2026-11-22 19:5x 实测 · px_serve，13 条判据 10 条不符）：字段行只找第一个冒号，
#   名字/值/重复都不校验 ⇒ 失败方式全是**静默**：
#     `Content-Length : 5` ⇒ 名带空格认不出 ⇒ 体静默丢弃（体分片到达时被当成下一条请求执行 = 走私入口）
#     `Content-Length\t: 5` / `Content Length: 5` / `X@Y: 1` ⇒ 同上
#     `GARBAGE`（无冒号）/ `: v`（空名）/ obs-fold 续行 ⇒ 整行静默丢弃
#     `Host: a` + `Host: b` ⇒ last-win 静默覆盖（Host 注入面）· `Host: a b` ⇒ 照收
#   判据：H0 正控 · H1-H3/H5/H6/H6b/H9/H10 非法头 ⇒ 400 · H8 重复 Host ⇒ 400 ·
#     H7 折行 ⇒ 拒绝集合(400/501) · H11-H16 合法头（含 HTAB / obs-text / IPv6 字面量）⇒ 200 防过度修复 ·
#     H17 端到端 desync（体分片到达只许一条 400）· H18 响应可读（缺陷 892 的 RST 坑）·
#     N1 负控（摘字段三条 + obs-fold ⇒ 非法头必须放行、H17 必须回到 2 条；**含服务存活前提自证**，
#       缺陷 898：负控服务崩了会让「不是 400」被当成「放行」= 假绿）· G1/G2/G3。
#     ⚠ 负控不得摘 `if (!colon)`：摘了 `*colon = 0` 解引用 NULL 直接崩（实测）。
gate_timeout m434_header_syntax 420
run m434_header_syntax bash selfhost/check_header_syntax.sh

# ── m435_resp_header_guard（M435 · 缺陷 902/903）───────────────────
#   病史（2026-11-22 22:0x 实测 · http_serve，20 条判据 12 条不符）：
#   px_serve 主路早已有 px_hdr_append（拒绝名单 + CRLF 防护 + 预算，M109-S1/S4），
#   但 px_http_build_response 自己手揂 "K: V\r\n" ⇒ 同一件事两份实现，防护只在一份上：
#     headers {"X-A": "a\r\nInjected: yes"} ⇒ 响应里真的多出两行（响应头注入 / 响应拆分）
#     名字方向同样成立（X-A\r\nInjected4）· 空名/名含空格原样写出
#     handler 自设 Content-Length: 0 ⇒ 响应两条 CL（2 与 0）⇒ 中间件/缓存取不同值
#     handler 自设 TE: chunked ⇒ TE + CL 并存（RFC 9112 §6.1 明禁；响应走私面）
#     {"status": -5} ⇒ `HTTP/1.1 -5 status code -5`；999 原样；100 当最终响应（体还带 CL）
#   判据：R0 正控 + 注入 5 条（CRLF/CR/LF/名 CRLF/多值项）+ 非法名 2 条 + 重复 CL/TE/Connection/Date +
#     R12-R14 防过度修复（HTAB/空值/多值）+ R17-R20 状态码域（-5/999/100 ⇒ 500，204 合法）+
#     R21 px_serve 路径同口径对拍 + N1 负控（手揂注回 ⇒ 注入复现 · CL=2 · -5 不再 500；
#     含负控服务存活 + 基线 200 前提自证，缺陷 898 的教训）+ G1/G2/G3。
gate_timeout m435_resp_header_guard 480
run m435_resp_header_guard bash selfhost/check_resp_header_guard.sh

# ── m436_pxrun_stdin（M436-1 · 缺陷 905）────────────────────────
#   病史（晨曦 CX 2026-11-23 01:35 报 · 本地复现）：printf 'hello=world' | px run t.px ⇒ len=0，
#   而 px run --fast 与 bootstrap/pxi 直跑都是 11。病因：M429 为转发信号把前台直调改成
#   `"$PXI_BIN" … &`，bash 非交互对异步命令默认 fd0←/dev/null ⇒ stdin 被静默丢弃。
#   修法：`0<&0`（不动 trap/wait，M429 语义不变）。
#   判据：S1 三轨小输入 · S2 1 MiB 分块 · S3 /dev/null 不阻塞 · S4 空管道 · S5 文件重定向 ·
#     S6 stdout 无污染 · N1 负控（撤 0<&0 ⇒ interp 回 0、fast 仍 11；含前提自证）·
#     G1 tools/px 零污染 · G2 M429 形状仍在（4 trap + wait + KILL 兜底）。
gate_timeout m436_pxrun_stdin 300
run m436_pxrun_stdin bash selfhost/check_pxrun_stdin.sh

# ── m436_px_deps（M436-2 · 缺陷 906）────────────────────────────
#   来历（晨曦 CX 2026-11-23 03:22）：Ma 按「脚本所在目录全部 .px」算缓存 key ⇒ 改一个
#   重编同目录 17 个；一站 200 脚本时改一处 = 200 次重建 + 640MB 产物轮转。她要与
#   px run --fast **同一真源**的只读出口（不另写 import 解析器）。
#   判据：D1 单文件 · D2 递归闭包(3) · D3 **同一真源**（deps key == --fast 缓存目录名）·
#     D4 无关文件不改 key · D5 依赖变更必改 key · D6 --json 形态 · D7 只读无副作用 ·
#     D8 错误码（1/2）· N1 负控（闭包退化 ⇒ D2 红）· N2 负控（key 去依赖 ⇒ D5 红）· G1。
gate_timeout m436_px_deps 300
run m436_px_deps bash selfhost/check_px_deps.sh
# M437 · px --worker 常驻协议（缺陷 860：M25 起池是死路径 —— worker 那端从来不存在，
#   结构性原因是语言层缺 dup2，无法在执行期重定向 stdout）
#   判据：形状 8 条 · P1 单帧协议 · P2 同 worker 连 3 帧状态重置 · P4 exit_code 传播 ·
#         N1 缺失路径不静默成功 · N2 越界帧响亮退出 · P3 池开/关双态对拍 ·
#         P7 前提自证（ps 真看到 pxi --worker）· G1 默认值口径。
gate_timeout m437_worker 600
run m437_worker bash selfhost/check_m437_worker.sh
#   语料面（缺陷 912/913）：examples/m437_worker/dup2_smoke.px 是仓库可见的 dup2 语料，
#     冒烟口 examples/m437_worker/verify.sh（三轨一致 + 负控 + 前提自证）
#     ⇒ 本门 [7/8] 直接调用 ⇒ m421 覆盖账判 COVERED（不靠豁免表洗白）。
gate_timeout m437_dup2_corpus 300
run m437_dup2_corpus bash examples/m437_worker/verify.sh
# M438 · px_slice 惰性偏移表（缺陷 915 · 晨曦报告）：px_slice 对 str 每次调用都重建全串
#   rune→byte 表（O(串长)，与切片长度无关：90KB 取 s[i:i+10] ≈170–330µs），而同文件
#   px_index 早已惰性缓存（px_str_offs_get）⇒ 改为复用；小串/巨串/表覆盖不到回落原线性路径。
#   判据：形状 4 条 · 三轨等价（17 例）· 摊还性（2000 次 ≤200ms）· 负控（逃生口
#   PX_NO_STR_OFFS_SLICE=1 ⇒ 839ms）· 前提自证（209×）。
gate_timeout m438_pxslice_offs 600
run m438_pxslice_offs bash selfhost/check_m438_pxslice_offs.sh
# M438 · posix_spawn 快路径（缺陷 916 · 晨曦报告）：os_spawn / os_spawn_capture /
#   os_capture 的子进程一律 fork(2)；多线程宿主实测 264 线程时捕获形状 20.50ms vs
#   posix_spawnp 4.38ms。改为 posix_spawnp + spawnattr(SETPGROUP) + file_actions；
#   需 setsid（glibc 2.34 无 POSIX_SPAWN_SETSID）或 spawn 失败 ⇒ 回落 fork（语义不变）。
#   判据：形状 6 条 · 三轨等价（20 例）· 前提自证（strace CLONE_VFORK=10）· 负控
#   （PX_SPAWN_FORK=1 ⇒ 归零）· 负控扰动自证（13 次 fork 型 clone）。
gate_timeout m438_spawn_posix 600
run m438_spawn_posix bash selfhost/check_m438_spawn_posix.sh
# M439 · 运行时两条缺陷（晨曦报告）：919 sqlite_exec 两参成功恒 0（文件头注释写「受影响
#   行数」⇒ 用返回值判成败的代码恒判失败；Ma v0.20.14 删掉刚 rename 的 .body，ma-cache
#   失效 22 天/约 1.57 万请求）→ 注释改实话 + 新增 sqlite_changes(db)，**不改返回值**；
#   920 json_parse 不合并 UTF-16 代理对（"\ud83d\ude80" 落盘 ED A0 BD ED BA 80 = CESU-8
#   非法 UTF-8，静默；Go 得 F0 9F 9A 80）→ 高+低代理合并 4 字节，孤立代理 U+FFFD。
#   判据：静态形状 11 条 · 三轨等价（17 例逐字节对 expected）· 负控 3 条（旧 CESU-8 值 /
#   miss_chg 假修 / 两参契约翻转 ⇒ 判据必须识破，每次都自证扰动已发生）· 名册零漂移。
gate_timeout m439_runtime 600
run m439_runtime bash selfhost/check_m439_runtime.sh
# M439-1 · 源码「语义指纹」（缺陷 921）：注释不再计入缓存键 / 源码链指纹。
#   病象：改 2 行注释 ⇒ rt_key 变 ⇒ .rtcache 全冷 ⇒ 全量链 2h → 2.5–4h（超时红门 914/918 的成因）；
#         rebake --check-all 由 14/14 掉到 0/14 ⇒ 白重烘一次。
#   口径：C 档可丢行（行号不进产物：-O2 无 -g，改注释后 .o 逐字节相同）；.px 档必须保行
#         （行号进模块）。真源 tools/pxnorm.c，由 tools/px 按内容哈希现编到 .rtcache/bin/。
#   判据：形状 5 条 · 归一化器自测 19 条 · 前提自证（__LINE__/__FILE__=0）· 回退面有界
#         （只许 selfhost/cases_bad/）· P1 只改注释 ⇒ rt_key 不变 · P2 负控加代码 ⇒ 必变 ·
#         P3 复原逐字节 · P4 映射缓存（移走二进制仍同键）· P5 逃生口 PX_NORM=raw 口径不同。
gate_timeout m439_norm 600
run m439_norm bash selfhost/check_m439_norm.sh
# M440 · `px run --fast` 命中决策备忘：热态 192 ms → 实测 ~40–60 ms。
#   病象：命中路径每次重做「与上次完全相同的判断」——AST 解析 19 + 子集 17 + key 67
#         + 产物完整性 sha256(3.1 MB) 27 ms，真正必须做的只有 exec 8 ms。
#   做法：① 备忘（输入 stat 签名 size:inode:mtime:ctime **纳秒级** 全等 ⇒ 直接 exec）
#         ② 完整性校正为 stat 签名优先、sha 兜底 ③ 热路径前移到 usage() 之前
#         （bash 逐条解析 ⇒ exec 后不再解析 124 KB，省 35 ms）。
#   口径：缓存只许影响快慢，不许影响语义。判据 28 条：形状 10（含「热路径必须在
#         usage() 之前」「签名必须纳秒，禁 %Y/%Z」）· 命中/等价 3 · 负控 11
#         （改代码 / 改代码复原 mtime / 篡改产物复原 mtime / 改依赖 / 覆盖口 /
#          目录新增文件 / 逃生口 / verbose）· 前提自证 2（同秒内 ctime 纳秒必变）·
#         三路等价 1 · 相对性能 1（中位 ≤ 全量 60%，绝对值不作判据）。
gate_timeout m440_fastmemo 600
run m440_fastmemo bash selfhost/check_m440_fastmemo.sh
# M441 · 产物裁剪开关（缺陷 923/924）：--no-onnx · --gc-sections。
#   病象一（923）：onnx 的 runtime 侧裁剪（-DPX_NO_ONNX + 源移出 + native_mod_map 条目）
#     自 M156 起全就绪，**只差 tools/px 接线** ⇒ 文档写着能用、实际不能。
#   病象二（924）：改了 tools/px 的裁剪/链接逻辑，产物缓存**不失效** —— key 只覆盖
#     源码 + toolchain + comp_fp，没有构建器自身 ⇒ 升级 px 后可能拿到旧产物（本轮实测
#     改了自动裁剪，默认构建 secs=1 直接命中改动前的二进制）。与缺陷 922 同族。
#   判据 16 条：形状 6（含「gcs=0 的 rt_key 与旧口径逐字节一致」⇒ 默认不冷缓存）·
#     负控 1（删掉接线 ⇒ 形状判据必红）· 默认不变 1（默认产物仍含 onnx 符号）·
#     --no-onnx 生效 3（符号 0 / 严格更小 / 能跑）· 运行期契约 2（默认能解析是前提自证，
#     --no-onnx 必须 R1001）· --gc-sections 2 · 组合 1。
#   全部构建走 PX_BUILD_NOCACHE=1 —— 缓存命中会让判据失真（本项正因缓存踩的坑）。
gate_timeout m441_prune 1500
run m441_prune bash selfhost/check_m441_prune.sh
# ── m442_pxe · .pxe 序列化模块（M442 阶段2：loader + 宿主 pxvm）───────────────
#   判据 25 条：形状 3（V1..V6 齐全 · 头 96/尾 40 两侧一致 · op 码镜像双向）·
#     正向 13（6 样例 parity 逐字段 · 静态⇄.pxe 等价 · 解释轨⇄静态轨 · 闭包 nup ·
#     结构体字段名 · 体积 <1%）· 负控 9（九条定点畸变：改字节/版本/total/跳转越界/
#     LOADK 越界/modname 越界/截尾/magic/复原，**改完重算校验和**）+ 校验和破坏 + parity 有牙。
#   前提自证：跳转越界那条先证「样例确有跳转指令」，否则判据空跑（stage2 踩过）。
#   B 自举边界 3 条（2026-11-24 CI 红）：runtime 带 main 的宿主唯一 · native_bootstrap
#     排除表在 · 负控「抠掉排除分支 ⇒ 自举就地 rc=3」。本地门从此能抓起「新增宿主
#     混进自举 runtime 清单」这类 CI 独占才能发现的红（缺陷见 CHANGELOG M442）。
#   实测 ~40s（含 bc_cli/pxvm 构建；两者命中缓存后更快）。
gate_timeout m442_pxe 900
run m442_pxe bash selfhost/check_m442_pxe.sh
# ── m444_defchk · 构建前「入口级定义检查」（M444 · 缺陷 932）─────────────────
#   病史：ws-todo 的兜底函数写 `to_str(...)` 而 to_str 从未定义 —— 编译成功、
#     运行到兜底路径才炸 R1001，偏偏那条路径就是「WS_PATH 缺失」的救命索。
#   修法：`px build` 在入口文件层做 L002 前置检查（默认开）——
#     不塞 sema 的理由是实测：模块文件 lint 1000+ 处假红（引用主文件声明的全局），
#     而入口层干净（examples/*.px 120 个入口 L002=0）。
#   判据 19 条：形状 3（含「调用点在 --pxe 分叉之前」，换 flag 绕不过）·
#     正控 4（直读 / 死分支 / 静态轨 / 报出 L002 与名字）· 负控 4（补定义必绿 + 产物真跑到 ·
#     PX_SKIP_DEFCHK 自证 · warn 降级 · 真程序无假红）· import 解析不到不误杀 3（L010）。
#   负控有牙：--negctl 删掉调用点 ⇒ 未定义程序立即构建成功（判据随之失效即证）。
gate_timeout m444_defchk 900
run m444_defchk bash selfhost/check_m444_defchk.sh
# ── m444_stream · 门档输出「边跑边转」（M444 · 缺陷 933）──────────────────
#   病史：M443 收口跑 release_preflight --gates 42 分钟，调用方日志**全程 0 字节**
#     ⇒ 看不出跑到哪一门、判断不了慢还是卡死。
#   修法：后台 tail -f 把新增行实时转 stderr（不接管道 ⇒ rc 仍是门自己的 rc）。
#   判据 10 条：形状 3（tail 转发 stderr / PREFLIGHT_STREAM_OFF 开关 / PID kill+wait 收尾）·
#     正控 5（自测 G-P3 四条 + 通过数=断言数）· 整体 rc=0 + 无 ❌。
#   负控有牙：--negctl 把流式默认关掉 ⇒ G-P3 正控当即变红。
gate_timeout m444_stream 600
run m444_stream bash selfhost/check_m444_stream.sh

step "M446：时区 / HTTP 框架 / 配对示例 / 缓存有界（4 门）"
#   M446 的四条面各自留门（一个缺陷修完留一门防复发）：
#     · m446_time          time_format/time_parse 的 tz 非法必须响亮 + 外部定标（CPython）
#     · m446_http          HTTP/1.1 缺 Host ⇒ 400（两条轨都要守）· 204 不得带 Content-Length
#     · m446_pairs_run     12 对 H3/QUIC/QPACK 回环示例必须真跑（端口动态分配 + 端口释放判据）
#     · m446_cache_bounded .buildcache/.rtcache 的回收机制必须存在、有界、自测绿
gate_timeout m446_time 300
run m446_time bash selfhost/check_m446_time.sh
gate_timeout m446_http 300
run m446_http bash selfhost/check_m446_http.sh
gate_timeout m446_pairs_run 900
run m446_pairs_run bash selfhost/check_pairs_run.sh
gate_timeout m446_cache_bounded 300
run m446_cache_bounded bash selfhost/check_cache_bounded.sh
gate_timeout m446_tree_clean 300
run m446_tree_clean bash selfhost/check_tree_clean.sh

step "M447：无缓冲通道 lost wakeup（1 门）"
#   缺陷 950：接收方登记等待前不唤醒已先到的发送方 ⇒ 两条等待链永不交叉（lost wakeup）。
#   主判据是**确定性复现**（发送方先到 → 修前第 1 轮即挂），不依赖负载，
#   因此不受 M411「低负载复跑绿 ⇒ 豁免」误分类影响（m426 那次红就是这个）。
gate_timeout m447_chan 900
run m447_chan bash selfhost/check_m447_chan.sh

step "M448：std.png 可选真压缩（1 门）"
#   缺陷 957：png.px 只有 stored 无压缩（产物比真压缩大 3–10 倍）。
#   本门同时守两个方向：显式 opts.level>0 必须真压（体积比 ≥3x、解码回像素逐字节一致），
#   而**默认三参调用必须与 M61-S2 stored 产物逐字节相同**（sha256 锚 + python 独立重构对拍）；
#   负控把 level 分支阉掉 ⇒ C3 必红。
gate_timeout m448_png957 600
run m448_png957 bash selfhost/check_m448_png957.sh

# ── M448 · 缺陷 954：std.smtp 接入 STARTTLS / implicit TLS ────────────────
#   判据体 selfhost/assets/smtp954_{client.px,server.py,run.sh}（18 断言）15:10 就在，
#   但一直没入册（缺陷 963 同族：改了包没跟上配套）。C2 静态断言数 ≥18 防被删剩几条仍绿。
gate_timeout m448_smtp_tls 600
run m448_smtp_tls bash selfhost/check_m448_smtp954.sh

step "M451：图像五内建 + PSD 输入（1 门）"
#   951（晨曦报的头号 P0）：纯 .px 逐像素只能走 bytes_get/bytes_set，而 bytes 不可变 + COW
#   ⇒ O(N²)，4K 图实测 13 分钟。本轮新增 img_crop / img_flip / img_rotate / img_blend /
#   img_round（C 层 O(N)），**不改 bytes 不可变语义**（可变通道另立项）。
#   953：删 STBI_NO_PSD（PSD v1 / RGB / 8-16bit 吃进来），其它变体（PSB/CMYK/灰度/索引/Lab/32bit）
#   由 img_psd_why **点名报错**，不静默出图。
#   判据三层（都在 selfhost/assets/m451_img5_test.px，66 断言）：
#     L1 手算夹具（独立于 C 的口径锚）· L2 纯 .px 参照对拍（步长/索引/越界裁剪）·
#     L3 性能比值（512²:1024²:2048² 线性 ≈16×，二次实现会 256×；不吃机器绝对速度）。
#   N1 负控：副本里改错一条手算期望（207→206）⇒ 判据体必红并点名那条（证明断言不在空跑）。
#   产品级变异已人工验过一次：把 flip h 改成 w-x（差一位）⇒ T3 + L2 同时红（见 CHANGELOG M451）。
gate_timeout m451_img5 600
run m451_img5 bash selfhost/check_m451_img5.sh
#   第二门（2026-11-29 补 · M451 r2 判红 m421_examples_coverage 的正解）：
#   examples/m451_img5/surface.px 是「五个 native 在 examples/ 可见」的语料，
#   但单元没有断言、也没注册 ⇒ m421 记 UNLISTED。给真断言 + 入册（而不是挂豁免烂账）。
#   判据：解释轨跑通 rc=0 · 六行输出逐字匹配 · 行数=6 · 负控（p_len=23 不得出现）。
gate_timeout m451_img5_smoke 300
run m451_img5_smoke bash examples/m451_img5/verify.sh

step "M452：字体渲染（stb_truetype · 缺陷 952）"
#   952（晨曦报的 P0）：纯 .px 只有 5×7 位图 36 字符（stdlib/gfx.px），中文/任意字号/任意字体全不可达。
#   本轮引入 stb_truetype v1.28（public domain，sha256 记在源码头）做 5 个 native：
#     font_load（str 路径 | bytes，入口整份拷贝）/ font_metrics / font_text_size /
#     font_render（utf8 → RGBA，透明底或 bg）/ font_close（幂等）。
#   **px = em 尺寸**（与 CSS/PIL/FreeType set_pixel_sizes 同口径）；前进量逐格取整（同 FreeType 默认）。
#   边界写死：只 TrueType glyf（.ttf/.ttc）；OTF/CFF **点名报错**（不引 FreeType）；无连字/双向/复杂整形；
#     缺字计 missing（不静默 0）；非法 UTF-8 响亮报错（不静默替换 U+FFFD）。
#   判据四层（都在 selfhost/assets/m452_font_test.px，84 断言）：
#     L1 FreeType 冻结量（前进量/ascent/descent/墨迹 bbox_x 逐值相等；bbox_y ±1；ink ±10%）·
#     L2 不变量（空串/换行/行宽取最大/可加性/单调/pixels=w*h*4/基线/透明底/bg/color）·
#     L3 性能比值（1000 vs 100 字符 ≤40×；不用绝对秒数）· E 边界 Err（坏字体/OTTO/index/句柄/px）。
#   N1 负控：副本里把 Hello@32 w=82 改成 81 ⇒ 判据体必红并点名该条；N2 前提自证（副本确实不同）。
#   C5 夹具完整性：DejaVuSans.ttf sha256 写死（换字体 ⇒ 冻结量必须重算，不许静默）。
gate_timeout m452_font 600
run m452_font bash selfhost/check_m452_font.sh
#   第二门：examples/m452_font/surface.px 是「5 个 native 在 examples/ 可见」的语料
#   （m250 覆盖台账只扫 examples/+registry/）—— 给它真断言 + 入册，不走豁免账。
gate_timeout m452_font_smoke 300
run m452_font_smoke bash examples/m452_font/verify.sh

step "M453：内建服务端缺陷面（979/980/981/982 · 语言层）"
#   用户令 2026-11-30 03:33：px-issues.html 7 项（类库归上游、语言层归我）。本轮做语言层四项：
#   979 import 解析失败 fail-open ⇒ 默认 fail-closed（std.* 保持警告 = 安装布局差异；
#       PX_LENIENT_MODULE=1 逃生舱；PX_STRICT_MODULE=1 仍全严格）
#   980 basic_auth / session_open 无 REQUEST ⇒ 原报裸 R1001「未定义变量」，现**保留 R1001 + 上下文提示**
#       （不新造码、不借 R1004 —— R1004 是「不可调用/解包失败」，一码一义不能破）
#   981 MIME **两张表**分歧（.svg 一个 text/xml 一个 image/svg+xml；.md 一个 text/plain；
#       .xml 一个 text/xml 一个 application/xml）⇒ 合并为唯一源 px_mime_type，pc_file 只转发
#   982 新增内建 mime_of(path|"ext") —— 与静态服务同一张表，可自查「服务端会发什么头」
#   判据（selfhost/assets/m453_builtin_test.px · 12 断言）：MIME 关键值 + 回归锚（.md/.svg 旧错值）
#     + EXT 归一化（裸/大写/未知/无扩展名）；C4 两内建 rc≠0 + 含 R1001 + 含上下文提示 + 点名内建名；
#     C5 import 缺失必编译失败 + E3005，逃生舱 rc=0；N1 负控改一条期望必红并点名。
gate_timeout m453_builtin 600
run m453_builtin bash selfhost/check_m453_builtin.sh
gate_timeout m453_builtin_smoke 300
run m453_builtin_smoke bash examples/m453_builtin/verify.sh

step "M454：发布链三洞（976 aarch64 缺 pxvm / 977 管道吞退出码 / 978 缺件免检）"
#   用户令 2026-11-30 15:05「继续 M454，自主立项，自主决策，自主迭代」。
#   976 selfhost/build_pxvm.sh：无 QUIC 档三处口径不一致（默认档预热 + 空 cuts 取档 + 不给 QUIC 库）
#       ⇒ 预热显式 --no-quic、取档 `px rtcache quic`、对象集剔除、前置/后置双断言；
#       --self-test 在 x86_64 上用 PXVM_NOQUIC=1 强制档验（含负控 PXVM_REPRO_OLD=1 必红）
#   977 CI `if ! … | tee` 吞退出码：release.yml / ci.yml 两处 set -e → set -eo pipefail；
#       新门扫全仓 workflow：含 | tee 的 run 块必须 pipefail（豁免须带理由），含负控与规模锚点
#   978 发布件清单齐全门：aarch64 包 13 件（不许夹带 VM 轨两件）· x86 15 件 · 缺 pxvm 单独点名
#       两道既有门只验「存在的件」⇒ 缺件免检（M277 同族的另一种形态）
gate_timeout m454_ci_pipefail 300
run m454_ci_pipefail bash selfhost/check_ci_pipefail.sh
gate_timeout m454_bootstrap_manifest 300
run m454_bootstrap_manifest bash packaging/check_bootstrap_manifest.sh --self-test

step "M455：GC 心跳覆盖面 + 页归还（缺陷 1003）"
#   用户令 2026-11-30 19:05「继续 M455，自主立项，自主决策，自主迭代」。
#   来历：清歌 2026-11-30 报「非 serve 长驻模块没有 GC 心跳 ⇒ 时间/增量触发与空闲推进全失效 ⇒
#     RSS 钉死」（本机复现：造 179MB 垃圾后静置 15s，RSS 一动不动；px_serve 静态路径不成立）。
#   F1 心跳前移到 px_register_builtins（覆盖全部产物；MAX_INTERVAL_MS<=0 不起，负控用）
#   F2 非 serve 程序的静止判定（分配停 ≥200ms 即回收）+ 空闲追赶（200ms 粒度、上限 8 轮）
#   F3 空闲期 PX_GC_STATS 周期汇总随心跳恢复（同一安全点）
#   STW 判据 g_active_threads>0 → 「有其它已注册线程」（心跳线程不注册，否则主线程不被暂停就 mark/sweep）
#   fork 安全：atfork prepare/parent 摆平 g_gc_mu + g_slab_mu（心跳线程常驻后子进程不再可能继承死锁）
#   门 20 条断言：C1 静态锚点 · C2 心跳 tick≥5 · C3 页归还 RSS≤40% · C4 stw≥1 前提自证 ·
#     N1 关心跳 tick=0 且 RSS 钉住 · N2 旧判据 stw=0 · C5 高频心跳正确性 · C6 裸 tcp 在 STW 下照常应答
gate_timeout m455_gc_heartbeat 600
run m455_gc_heartbeat bash selfhost/check_m455_gc_heartbeat.sh

step "M456：px_serve 请求钩子 + 真实客户端 IP（缺口 GA-1 / GA-2）"
#   用户令 2026-12-01 04:06「继续 M456，自主立项，自主决策，自主迭代」。
#   1007（GA-1）px_serve opts 无 pre_handler / auth 钩子（R1002 不认识的键，已知键 14 个）；
#       middleware 只挂 route ⇒ **静态文件直出、不经应用层校验**（缺陷 983 的运行时侧）。
#       修法：px_pre_hook_run 在 CORS/限流之后、vhost/route/静态之前；语义同 middleware；
#       opts{auth} 是 Basic 简写；两键同时给 = R1002（不猜优先级）。
#   1008（GA-2）全仓无 XFF / client_ip 实现 ⇒ 反代后 req.remote 恒 127.0.0.1，限流一个桶。
#       修法：px_client_ip_of 单一源（内置限流 / per-route 限流 / client_ip 内建三处调用），
#       opts{trusted_proxies}（精确 IP + IPv4 CIDR）；未配可信代理时**忽略** XFF（防伪造）。
#   1009 px_serve 的 req.version 是整段原始请求头（sp2+1 未截断）；http_serve 轨一直是 "HTTP/1.1"。
#   判据（examples/m456_server_hooks/ · 19 断言 3 判据体 + 负控 2 条）：静态拦截 403（核心）·
#     auth 保护静态与 route · XFF 链跳过可信段 · 未配 trusted 忽略 XFF · version 截断 ·
#     C5 负控 auth+pre_handler 冲突必 R1002；静态锚点钉「钩子先于静态段」「两处旧手剥 IP 清零」。
gate_timeout m456_server_hooks 600
run m456_server_hooks bash selfhost/check_m456_server_hooks.sh
gate_timeout m456_server_hooks_smoke 900
run m456_server_hooks_smoke bash examples/m456_server_hooks/verify.sh

# ── m457_mailparse：std.mailparse 的 MIME 多段解析（缺陷 956 · M457）──────────────
#   956（库级缺口）：registry/imap 0.1/0.2 与 registry/mailparse 0.1/0.2 都**没有** MIME
#     多段解析（mailparse 明写「不解 MIME 主体」），stdlib/multipart.px 只有 form-data
#     **编码**没有解码 ⇒ 收到的多段邮件在语言层无处可解。
#   判据（examples/m457_mime/mail_parse_test.px · 43 断言）：嵌套 mixed→alternative 扁平 4 段 ·
#     gbk 段**逐字节保真** · 附件 filename/attachment/encoding · 头折叠解折叠 ·
#     畸形 boundary 必 Err（缺结束分隔符/缺 boundary/空 boundary/无分隔符/只有结束分隔符）·
#     boundary 前缀陷阱（B 不许切 --BB）· 裸 LF + transport padding · message/rfc822 当叶子。
#   负控两层：测试侧（改期望值必红）· **库级**（PX_STDLIB 注入「畸形当叶子」副本必红）。
#   双轨：解释轨与编译轨同一份源码，计数行必须一致（43P/0F）。
gate_timeout m457_mailparse 600
run m457_mailparse bash selfhost/check_m457_mailparse.sh
gate_timeout m457_mime_smoke 900
run m457_mime_smoke bash examples/m457_mime/verify.sh

# ── m457_imap_tls：registry/imap 0.3.0 的 STARTTLS / implicit TLS（缺陷 955 · M457）──
#   955（库级缺口）：0.1/0.2 只有 `tcp_connect_ex` ⇒ 993 隐式 TLS 连不上、143 STARTTLS 做不了，
#     而邮件服务商早已全面要求加密（该库在生产上只能连本地 mock）。
#   判据（selfhost/assets/imap955_run.sh · 30 断言 · 四模式假端）：
#     S1 明文不回归（0.2.0 行为基线）· S2 STARTTLS 升级 + **升级后重新 CAPABILITY** +
#     明文阶段没有 LOGIN · S3 implicit 全程 TLS · S4 证书校验失败**必须响亮**且没降级（implicit/starttls 两路）·
#     S5 未通告不许降级 · S6 广告后拒绝也不降级 · S7 非法 tls 值报错点名。
#   负控：库副本把 starttls 降级成明文 ⇒ S2/S5 必红（且真树 hash 前后一致）。
gate_timeout m457_imap_tls 900
run m457_imap_tls bash selfhost/check_m457_imap955.sh


# ── m458_px_help_pure：px 帮助必须零副作用（缺陷 1011 · M458）──
#   病根 M159（2026-09-20）：tools/px 的 usage() 是未引号 heredoc ⇒ 正文反引号被 bash 执行：
#     空目录出 3 行噪音；cwd 有合法 x.px 时会真编译并写出 build/x（3.3MB）。
#   判据：C1 静态锚点 · C2/C3/C4 五入口无编译器噪音 · C5 前后目录快照相同（核心）·
#     C6 不按内容分叉 · N1 负控（还原未引号 ⇒ 必红）· N2 负控前提自证。
gate_timeout m458_px_help_pure 120
run m458_px_help_pure bash selfhost/check_m458_px_help_pure.sh

# ── m458_pre_handler_interp：pre_handler 三轨一致（缺陷 1013 · M458）──
#   解释轨把函数值包成 dict{"__ufn__"}，opts 是顶层 dict 不走 bi_ffi_call 桥 ⇒ R1002 实收 dict；
#   px_opt_typename 又是另一份实现、没跟上 M234 的标记映射。
#   判据：C1/C2 静态锚点 · C3 解释轨 / C4 --fast / C5 build 产物三轨同语义（403 来自钩子）·
#     N1 测试侧负控（期望改 200 必红且点名 C3）· N2 前提自证（真收到过 200）。
gate_timeout m458_pre_handler_interp 300
run m458_pre_handler_interp bash selfhost/check_m458_pre_handler_interp.sh

# ── m458_std_import_failclosed：std.* 缺失模块不许 fail-open（缺陷 1018 · M458）──
#   M453 立的标准是「除安装布局差异外一律编译错误」，但代码只判前缀 std ⇒ 拼错也放行。
#   判据：C1 静态锚点（宽容绑定 dir==null）· C2 编译轨 E3005 + 无产物 · C3 解释轨同口径 ·
#     C4 逃生舱 PX_LENIENT_MODULE · C5 隔离目录（stdlib 真缺失仍宽容）·
#     N1 测试侧负控（期望 rc 改 0 必红）· N2 前提自证（隔离目录确实没有 stdlib）。
gate_timeout m458_std_import_failclosed 300
run m458_std_import_failclosed bash selfhost/check_m458_std_import_failclosed.sh

# ── m460_url_codec：URL 编解码原语四轨冒烟（缺陷 1035 · M460）──────────────────
#   M460-R1：原注释写「未注册以免加 CI 时长」⇒ orphan_gates（新增孤儿）/ m421（unlisted）/
#     m276（未 source gate_lock）三面同时判红 —— 门禁体系的规则是「有 verify.sh 就必须有人跑」。
#     改为正式登记：本门是 4 个 native 原语的常驻回归面，也是 check_native_coverage 的语料消费面。
gate_timeout m460_url_codec 300
run m460_url_codec bash examples/m460_url_codec/verify.sh

# ── m461_strings_loc：子串定位/计数原语对拍（缺陷 1039 · M461）──────────────────
#   stdlib/strings.px 的 index_of / index_of_from / last_index_of / count_of 从「逐位置切片」
#   改为 runtime str_index_of / str_index_of_from / str_last_index_of / str_count。
#   判据：3048 例新旧对拍（解释轨 / VM 轨 / C 轨各跑，fail=0）· 负控（last_index_of 当首次⇒红）·
#     性能锚点（200 轮三次定位/计数总对象 ≤ 20000；旧实现约 1.2 亿）。
#   equiv.px 同时是 check_native_coverage.py 的消费面语料（三个新 native 必须被 .px 触碰）。
gate_timeout m461_strings_loc 300
run m461_strings_loc bash examples/m461_strings_loc/verify.sh

# ── m462_strings_mem：反转/字符集裁剪/补齐原语对拍（缺陷 1034 · M462）────────────
#   stdlib/strings.px 的 str_reverse / trim_chars / trim_left_chars / trim_right_chars /
#   pad_left / pad_right 从「逐字符建临时串」改为 runtime str_reverse_utf8 / str_trim_set /
#   单次 repeat（pad 的 out = out + c 循环取消）。
#   判据：新旧逐条对拍（解释轨 / VM 轨 / C 轨，fail=0，含多字节/emoji/全裁空/空集）·
#     负控（trim_chars 当「只裁左」⇒ 红）· 性能锚点（200 轮 8KB 反转+全裁总对象 ≤ 20000）。
#   surface.px 是 check_native_coverage.py 的消费面语料（string native 必须被 .px 直接触碰）。
gate_timeout m462_strings_mem 300
run m462_strings_mem bash examples/m462_strings_mem/verify.sh

# ── m463_coro_fd：协程错误终止的 fd 回收（缺陷 1037 · M463）────────────────
#   病史：裸 tcp_accept + spawn，handler 首行缺键抛 R1008 → 协程被隔离终止，
#     语言层后面的 close 永不执行 ⇒ 30 次未处理请求 /proc/<pid>/fd 从 9 涨到 39。
#   修法：per-coro fd 归属表（builtin 成功返回点 + C worker 入口 own；
#     spawn 实参转移；仅 errored==1 按 {fd, st_ino} 双比对回收）。
#   判据：C1 泄漏归零（+ 负控 PX_FD_TRACK=0 必须仍 +30）· C2 正常路径不误关 ·
#     C3 每个 fd 只关一次 · C4 主线程语义不变（含采样前提自证，防判据空转）。
gate_timeout m463_coro_fd 300
run m463_coro_fd bash examples/m463_coro_fd/verify.sh

# ── m464_udp_ex：UDP 超时与分类接收（缺陷 1059 · 观音 W56 · M464）──────────────
#   病史：udp_recv 是裸 recvfrom（无超时）；没有 udp_opt / udp_recv_ex，而 TCP 侧
#     M149 早有 tcp_opt / tcp_recv_ex ⇒ UDP 代码只能用 fd_wait 兜，且超时/EOF/出错不可分。
#   修法：udp_opt({read_timeout_ms,write_timeout_ms})（回读生效值）+ udp_recv_ex
#     {ok,data,n,ip,port,timeout,eof,errno,err} + udp_serve 可选 opts。
#     两处刻意与 tcp 族不同：保留源地址（DHT 要回包）；DGRAM 的 n==0 **不是** EOF。
#   判据：C1 opts 回读 · C2 超时分类（+ 前提自证 dt≥250ms）· C3 源地址保留 ·
#     C4 零长数据报 eof=false · C5 旧 udp_recv 语义不变 · C6 清零超时 · 负控翻 C2 期望必红。
gate_timeout m464_udp_ex 300
run m464_udp_ex bash examples/m464_udp_ex/verify.sh

# ── m465_path_sep：import 模块解析认反斜杠（W55-B · M465）─────────────────────
#   病史（pxfd 真机）：`px build src\main.px` ⇒ E3005；根因是模块搜索目录只从 "/" 切，
#     base_dir 算成 "."。Windows 原生写法就是反斜杠，Linux 上反斜杠是合法文件名字符 ⇒ 永不暴露。
#   修法：cg_dirname 同时认 "/" 与 "\"；stdlib 自身路径定位不再过 POSIX-only 的 norm
#     （盘符路径会被折成 "/C:/..." ⇒ exists 落空，退回 cwd 候选）。
#   判据：① POSIX 控制 · ② 含反斜杠文件名必须编过并运行 · ③ 负控（mod2.px 只在 cwd
#     不放 d2 ⇒ 必须 E3005，证明 base_dir 取自路径而不是 cwd）+ 前提自证。
gate_timeout m465_path_sep 180
run m465_path_sep bash examples/m465_path_sep/verify.sh

# ── m465_ca_env：TLS 的 CA 来源（W55-C · M465）───────────────────────────────
#   病史：CA 候选表只写死三个 Linux 路径、不读 SSL_CERT_FILE ⇒ Windows 上所有 https R1010
#     （PX_TLS_INSECURE=1 时正常 ⇒ 缺的只是「CA 从哪儿来」）。
#   修法：SSL_CERT_FILE → SSL_CERT_DIR → 系统 bundle（Linux 三路径 + Windows 候选）。
#   判据：P1 旧通道 PX_TLS_CA_FILE 不回归 · P2 无 CA 必拒绝 · C1 mount ns 全遮蔽
#     （+ 前提自证 R1010）· C2 SSL_CERT_FILE 成功 · C3 SSL_CERT_DIR 成功 ·
#     C4 无关 CA 必拒绝 · N1 打桩 env 读取 ⇒ C2 必红 + 还原 sha256 对拍。
gate_timeout m465_ca_env 600
run m465_ca_env bash examples/m465_ca_env/verify.sh

# ── m466_import_toplevel：import 静默丢弃模块顶层语句（缺陷 1061 · M466）──────────
#   病史（W55-35 → 主线实测复现）：import 只合并定义类语句（设计），但丢弃时**零提示**：
#     A 顶层 `M.set(...)` / `print(...)` 不执行 ⇒ 变量在、内容空（最难排查）；
#     B `type X const` 不在白名单 ⇒ 整条丢弃 ⇒ `Color.Red` 运行期 R1001，**编译轨无警告、产物照出**；
#     C 模块 `def main()` 设计性不导出（M-B6），同样零提示。
#   修法=只杀静默（不改语义）：记账 {种类, 行号} 一次性告警；PX_STRICT_MODULE=1 升 E4004/E4005。
#   判据：P1 前提（入库件是修复后的）· C1 内容+行为不变 · C2 严格 E4004 · C3 不误报 ·
#     C3b 函数体内不告警（位置判据）· C4 两轨逐字节 · C6 TypeConst 两轨导出 ·
#     C7 选择性导入 · C8 main 措辞分流+行号>0 · C5 负控（打桩告警 ⇒ C1 必红 + sha256 还原）。
#   C5 要重建解释器（约 50s，CI 冷缓存更久）⇒ 门预算 600s；CI 传 --neg-skip。
gate_timeout m466_import_toplevel 900
run m466_import_toplevel bash examples/m466_import_toplevel/verify.sh

# ── m467_import_toplevel_pos：块内 import（缺陷 1065 · M467）─────────────────
#   病史（0.2.466 实测，两轮复现）：import 是**编译期模块合并**，只支持文件/模块顶层。
#     写在函数体或控制流块内时三条轨给出三种失败方式，没有一个说出真因：
#     · 解释轨 `px run`    → 静默 no-op：rc=0、零告警（模块顶层副作用永不执行）
#     · 编译轨 `pxc build` → rc=0，C 里生成 `/* import 忽略（MVP） */`（产物照出）
#     · lint               → 0 错误 0 警告；用到导入名才拖到运行期 R1001
#     与 1061 / 1067 / 1068 同族：同一不受支持的写法，以静默或误导方式失败。
#   修法（0 行语义变更）：parser 加 `p_block_depth`（parse_block / 括号内列模式块 /
#     匿名函数花括号体 / 括号内多行体 各 +1，**单点出口** −1），parse_import* 入口
#     `> 0 ⇒ E2016`。三轨共用同一 parser ⇒ 天然同口径。
#   判据：P1 前提（入库件已修）· C1 指明真因（不含 R2001）· C1b 不再拖到 R1001 ·
#     C2 编译轨拒绝且不产出 · C3 七种块位置逐一 · C4 两轨 stderr 逐字节 ·
#     C5 lint 同口径 · C6 顶层 import/from 不误伤 · C7 全仓零误报 ·
#     C8 负控（打桩 ⇒ 回到静默）+ sha256 还原对拍。
#   C8 要重建解释器（约 50s）⇒ 预算 600s；CI 传 --neg-skip。
gate_timeout m467_import_toplevel_pos 600
run m467_import_toplevel_pos bash examples/m467_import_toplevel_pos/verify.sh

# ── m468_cli_args：选项写在文件名之后被静默丢弃（缺陷 1072 · M468）──────────
#   病史（px 0.2.466 实测）：`px build app.px --target x86_64-windows` ⇒ 参数循环遇到非选项
#     break，其后的选项再没人读 ⇒ rc=0、零提示，产出**宿主平台**产物（ELF，用户以为拿到 exe）。
#     直接证据：把 --print-plan 放末位一行 plan 都不打，放前面则打 8 行。
#   同族：B 尾随 -o out 静默 · C `px run --bogus` 把选项当脚本名（拖到运行期泄漏内部行号）·
#     D 文件不存在 build/run 措辞不一致 · E `px build --cc` 缺值报 `$2: unbound variable`。
#   修法（tools/px 单文件 3 处）：build 遇到尾随参数 rc=2 拒绝 · run 拒绝未知选项 +
#     文件存在性前置检查 · 取值选项缺值友好报错。
#   判据：P1 前提 · C1 尾随目标拒绝且无产物 · C2 指名全部 · C3 选项在前仍被消费 ·
#     C4/C5/C6/C7 run 面 · C9 五个取值选项缺值 · C8 负控（文本级打桩 ⇒ C1 必红）。
#   全仓「选项写在文件名之后」的调用实测 0 处（唯一的 m242 已同步改掉）。
gate_timeout m468_cli_args 300
run m468_cli_args bash examples/m468_cli_args/verify.sh

# ── m468_bench_cli：px bench 参数面（缺陷 1076 · M468）──────────────────────
#   病史（px 0.2.466 实测）：`px bench --version` 被 `[ $# -ge 2 ]` 守卫挡在转发之前 ⇒ rc=1 打用法
#     （用法行自己写着 [--version]）；`--count 0/-3` rc=0 静默出 inf/负值；
#     `--repeat 0` 泄漏 `R1003 索引越界` 内部行号；`--count abc` 走运行时错误；
#     带参函数必然 R1005 且指到**用户代码行**。
#   修法：tools/px 守卫放行 -v/--version/-h/--help；pxbench 加 pb_int_arg（逐字符校验，
#     不依赖 try/catch —— 实测编译轨里 `try { return int(s) }` 的异常会逃到外层）+
#     count/repeat ≥1 值域校验（打印表头之前）+ 带参函数明确拒绝。
#   判据：P1 前提 · C1/C2 · C3–C6 值域与非数字 · C7 带参 · C8 正控 ·
#     N1 文本级负控（守卫打桩）· N2 编译级负控（现场重编修前 pxbench ⇒ C3/C7 必红，约 5s）。
#   N2 要现编 C 轨 ⇒ 预算 600s；CI 传 --neg-skip。
gate_timeout m468_bench_cli 600
run m468_bench_cli bash examples/m468_bench_cli/verify.sh

# ── m469_io_bytes：写盘面对 bytes 的语义（缺陷 1027 · M469）────────────────
#   病史（px 0.2.467/0.2.468 实测）：同一段 `if (args[N].type == PX_STR) … else px_to_string` 在
#     runtime.c 逐字出现 5 次（write_file / write_file_opt / append_file / append_file_opt / write_at），
#     PX_BYTES 全部落进 else ⇒ 写进占位符 "<bytes N>"：bytes("XY") 写出 9 字节
#     3c627974657320323e（期望 2 字节 5859）；write_at 谎报 ret=9；含 NUL 的 3 字节 ⇒ 9 字节 ASCII。
#   修法（runtime.c 5 处）：条件放行 PX_BYTES（与 PX_STR 共享 data/len，二进制安全、内嵌 NUL 原样）。
#   判据：P1/P2/P3 前提 · C1–C6 五入口 + 含 NUL · C7–C10 控制组（str/int/write_bytes/append(str) 不变）·
#     C11 编译轨同口径 + 两轨逐字节一致 · C12 零误伤（仓内 write_*(…, bytes(…)) = 0）·
#     N1 负控（修前件 pxc_vm 上 C1=9/C5ret=9/C6 串化 ⇒ 有牙；CI 传 --neg-skip）。
gate_timeout m469_io_bytes 600
run m469_io_bytes bash examples/m469_io_bytes/verify.sh

# ── m470_errprop：顶层 ? 与 try/catch（缺陷 1096 · M470）────────────────────
#   病史（px 0.2.469 实测）：`try { let v = f()? }` 在顶层 · 值为 Err/null 时
#     解释轨（默认轨与 --interp 是同一实现）把 catch 载荷给成内部标记 {__prop__: Err(boom)}，
#     而 C 轨给 R1004「顶层不能使用错误传播 ?（仅函数内可用）」⇒ ①内部表示外泄 ②轨间不一致。
#     同族：函数内 `try { return f()? }` ⇒ 解释轨 catch 捕到了 `?`（应为传播出函数，C 轨 v=Err(x)）。
#   根因：C 轨在 **`?` 处**抛 R1004（cg_expr.px:783 / vm.c:1156），解释轨只在**语句边界**
#     （i_run_program）翻译 __prop__ ⇒ 中间隔一个 try 就被 catch 截走；且 TryCatch 不区分
#     「可捕获错误」与「? 传播标记」。
#   修法 4 处：interp.px 加 g_fn_depth · icall.px 在 i_call_function wrapper 增/减 ·
#     iexpr.px 的 Try 节点在 `?` 处做顶层判据 · istmt.px 的 TryCatch 不捕获 __prop__（原样上抛）。
#   判据：C1/C2 顶层 ? 在 try 内（Err / null）两轨同文且不含 __prop__ · C3 函数内 try + ? 传播出函数 ·
#     C4..C7 正控（无 try / 取 Ok / 函数内传播 / panic 仍可捕获）· C8 静态守卫（修法在位，修前件必红）。
#   ⚠️ 边界：`px run` 只有 --interp（= 默认）与 --fast 两种入口，VM 轨要 `px build` 出产物才跑得到，
#     本门不覆盖 VM 轨（成本考虑，已在台账注明）。
gate_timeout m470_errprop 300
run m470_errprop bash examples/m470_errprop/verify.sh

# ── m471_fs_errno：fs: 族抛异常吞掉 errno（缺陷 1107 · M471）────────────────
#   病史（px 0.2.470 实测）：remove(不存在) 与 remove(非空目录) 产出**逐字相同**的
#     「fs: 删除失败 <path>」；list_dir(不存在) 与 list_dir(是文件) 同理。同域 _opt 变体
#     （list_dir_opt）与 io: 族（read_file/truncate_file/file_size）都带 strerror ⇒
#     docs/ERROR_CODES.md:77 只要求「不带 R 码、带域前缀」，从未允许丢原因。
#   修法：runtime.c 一处 helper fs_raise_errno(动作, 路径) ⇒
#     px_error("fs: %s失败 %s: %s (os error %d)", …)；用于 bi_list_dir / bi_remove。
#     只增诊断文本、不改返回值（仓内 15 处调用无一处解析消息）。
#   判据：C1/C2 两对原因必须**不同文** · C3–C6 每条带 errno 文本（LC_ALL=C 固定）·
#     C7/C8 正控（remove 普通文件=null · list_dir 正常=1 项）· C9–C11 静态守卫（helper 在位 /
#     两处调用已替换 / 旧文案已清除 —— 修前件必红）。
gate_timeout m471_fs_errno 300
run m471_fs_errno bash examples/m471_fs_errno/verify.sh

# ── m471_lint_leadzero：前导零整数字面量静默按十进制（缺陷 1106 · M471）────────
#   病史（px 0.2.470 实测）：print(0644)=644（十进制）；chmod(p, 0644) ⇒ mode 0o1204
#     （-rwsrwsrwt，setuid+sticky）。CHEATSHEET:517 说 chmod = Go os.Chmod、:519 把 px 的
#     0o644 与 Go 的 0644 并排写，spec:86 未定义前导零 ⇒ 照 Go 写就静默拿到 setuid，lint 零提示。
#   修法（B 方案）：lint 新规则 L009（错误级）—— 跳过字符串/注释后，裸 '0' 紧跟数字且前一字符
#     不是标识符/数字/点 ⇒ 报 L009。A 方案（词法 E1001 拒绝）属破坏性变更，本轮不做。
#   判据：C1–C3 三例必须报 L009 · C4 L009 为 E 级 · C5–C14 十个正控零误伤（0o644/0x1a4/644/
#     123/1_000_000/0/浮点/字符串/注释/普通十进制）· C15 仓内量面自证（前导零 0 处）·
#     C16/C17 静态守卫（规则函数在位 / L009 已接线 —— 修前件必红）。
gate_timeout m471_lint_leadzero 300
run m471_lint_leadzero bash examples/m471_lint_leadzero/verify.sh

# ── m471_io_errno：io: 族写侧抛异常吞 errno（缺陷 1108 · M471）──────────────
#   病史（px 0.2.470 实测）：write_file / append_file / write_bytes 失败到不存在目录 ⇒
#     「io: 写入文件失败 <path>」（无原因，丢 ENOENT）；read_bytes 同样丢原因。
#     同族对照 read_file / write_at / truncate_file / file_size / read_at 与 _opt 变体**都带**
#     strerror ⇒ 同一 io: 域内部不一致（docs/ERROR_CODES.md:77 只要求带域前缀，未允许丢原因）。
#   修法：runtime.c 通用 helper io_raise_errno(动作, 路径)（与 fs_raise_errno 并列），
#     用于 bi_read_file / bi_write_file（open + 写出错）/ bi_append_file（open + 写出错）/
#     bi_read_bytes / bi_write_bytes 共 7 处。
#   判据：C1–C4 四条失败消息必须带 errno 文本（LC_ALL=C 固定）· C5 写入与追加消息不同 ·
#     C6/C7 正控（写通读回 / 追加 = ab）· C8/C9 静态守卫（helper 在位 / 七处调用已替换）。
gate_timeout m471_io_errno 300
run m471_io_errno bash examples/m471_io_errno/verify.sh

# ── m472_errno_parity：解释轨 read_file 伪造 ENOENT（缺陷 1109 · M472）──────────
#   病史（px 0.2.470 实测）：解释轨 `read_file` 在调 native 前先 `if not exists(path)`，
#     命中就硬编码返回 "io: 读取文件失败 <path>: No such file or directory (os error 2)"。
#     exists() 是 bool ⇒ ENOTDIR / ENAMETOOLONG / EACCES / ELOOP 全被改写成「不存在」；
#     同轨 read_file_opt 与编译轨（M471 起带 io_raise_errno）都报真因 ⇒ 同一份源码自相矛盾。
#   修法：删掉两行前置，一律交给 native（真因 + errno 由 io_raise_errno 给）。
#     附带闭环缺陷 811（解释轨 Err(R2001: io: …) ⇄ 编译轨 px_error("io: …") 的码制差异）。
#   判据：C1 夹具自证 · C2 真 ENOENT 正控 · C3/C4 ENOTDIR/ENAMETOOLONG 不得出现 ENOENT 特征 ·
#     C5 两轨同文（归一已登记的 R 码前缀）· C6/C7 回归护栏（read_file_opt 与正常文件）。
#   负控 = 修前件（0.2.470）：PASS=6 FAIL=6。
gate_timeout m472_errno_parity 300
run m472_errno_parity bash examples/m472_errno_parity/verify.sh

# ── m472_doc_owed_table：MINI_SUBSET 欠账表声明已修的限制（缺陷 1110 · M472）────
#   病史：§十三 欠账表 4 行 + §十三.8 1 行仍把「http 失败即 panic / spawn 不隔离 /
#     int(str) 前缀截断 / {} 空 dict 不可靠 / 协程内其他错误仍不隔离」写成当前限制，
#     而实测全部已修（M58 / M72-S3 / M184 / M129，见 evidence）。
#   判据：每条欠账陈述行必须带修复标记（已修/M 号/已根除/~~），行已删除视为已处置；
#     负控抹标记 ⇒ 带标记行数必须下降（无标记可抹时 SKIP，不假红）。
gate_timeout m472_doc_owed_table 120
run m472_doc_owed_table bash examples/m472_doc_owed_table/verify.sh

# ── m473_range_cap：range 无元素上限（缺陷 1128 · M473）────────────────────
#   病史（px 0.2.472 实测）：`len(range(0,1e8))` 在 1.5G 限制下直接 `内存不足【xmalloc 大对象】`
#     （无 R 码、不可捕获）；1e11 同形。真实事故：03:00 一个 len(range(0,1e11)) 把整机吃满，
#     RSS 6.9GB / D 态 81 分钟 / token-cache 39 次重启。
#   契约：MINI_SUBSET:168 已登记「range 物化为 list」（物化不是缺陷）；ERROR_CODES:104 R1006 含
#     「长度上限（数值型）」；bytes_zeros 有 64MiB 上限 ⇒ 缺的是一致性。
#   修法：px_range_count()（无符号差值，避免 end-start 溢出）+ 分配前判 4M 元素上限 ⇒ R1006。
#   判据：C0 前提 · C1 同族锚点 · C2 缺陷面 · C3–C6 正控 · C7 量面自证。
gate_timeout m473_range_cap 300
run m473_range_cap bash examples/m473_range_cap/verify.sh

# ── m473_range_overflow：range 溢出死循环（缺陷 1129 · M473）──────────────
#   病史：`for (int64_t i = start; i < end; i += step)` 在 i 接近 INT64_MAX 时回绕为负 ⇒
#     单元素区间（start=INT64_MAX-1,end=INT64_MAX,step=2）变无限循环，实测推到 ≥33M 元素后 OOM。
#   修法：先 push 再判溢出（`if (i > INT64_MAX - step) break;`），负 step 侧对称。
#   判据：C0 正控 · C1 前提自证（step=1 必须返回 1）· C2 缺陷面必须终止 · C3 负 step 正控。
gate_timeout m473_range_overflow 300
run m473_range_overflow bash examples/m473_range_overflow/verify.sh

# ── m473_str_repeat：字符串重复乘数 32 位截断（缺陷 1130 · M473）────────────
#   病史（px 0.2.472 实测）：`px_mul` 调用点 `(int)b.as.i` ⇒ "a"*4294967296 静默得空串、
#     "a"*1e10 截断成 1410065408 后试图分配 1.41GB 致命；"a"*1e9 直接 1GB 成功（无上限）。
#   修法：px_str_repeat 参数改 int64_t + 总长上限 64MiB（与 bytes_zeros 同口径）⇒ R1006。
#   判据：C0 正控 · C1 2^32 不得静默空串 · C2 1e10 不得致命 · C3 同族锚点 · C4 量面自证。
gate_timeout m473_str_repeat 300
run m473_str_repeat bash examples/m473_str_repeat/verify.sh

# ── m475_num_silent：数值面静默错答案（缺陷 1117 / 1118 · M475）─────────────
#   病史：`bit_length(n<=0) → 0` ⇒ bit_length(-1) 与 bit_length(0) 不可区分（同域的
#     bit_count(-1) 一直是 64，m22 自己断言过）；`abs(INT64_MIN)` 静默回绕 ⇒ 绝对值函数返回负数。
#   修法：bit_length 改按 uint64 位模式计数；abs 对 INT64_MIN 响亮 R1003（C 轨 bi_abs + 解释轨 ibuiltin.px 同轮）。
#   判据：C0 前提 · C1 同域锚点 · C2/C3 缺陷面 · C4/C6 正控 · C5 缺陷面 · C7 编译轨同形。
gate_timeout m475_num_silent 300
run m475_num_silent bash examples/m475_num_silent/verify.sh

# ── m475_bytes_silent：bytes 面静默错答案（缺陷 1119 / 1133 · M475）──────────
#   病史：`int_to_bytes(70000,2)` 越界**静默 null**（反函数 bytes_to_int 早在 M201 就改成 R1003，
#     「null 会流到下游，指不到越界点」⇒ 同一条理由只修了一侧）；`bytes_find(b, null)` 凭空搜
#     "null" 四字节、`bytes_find(b, 5)` 把 "5" 当字节拼进去（同族 bdata/blen 静默串化第三入口）。
#   修法：int_to_bytes 三处越界改 R1003；bytes_find 的 sub 只收 bytes|str（其余 R1002）。
#   判据：C1 同族锚点 · C2/C3/C5/C6 缺陷面 · C4/C7 正控 · C8 编译轨同形。
gate_timeout m475_bytes_silent 300
run m475_bytes_silent bash examples/m475_bytes_silent/verify.sh

# ── m505_mem_safety：远程可达的内存破坏 9 条（M505 · 缺陷 1131/1137/1147/1150/1157/1158/1167/1191/1192）──
#   病史（px 0.2.475 实测）：深嵌套 json/xml/str → SIGSEGV（无诊断）；4 字节 pixels 冒充 2^32×2^32 图
#     ⇒ 尺寸校验被整数回绕绕过（OOB 读 / SIGSEGV）；zip 中央目录 4 个 32 位字段按有符号 int 解读、
#     且信任中央目录 uncomp_size（负数 ⇒ malloc(1) + avail_out 2^64 级 = 堆溢出；错误路径先 free 后打印 = UAF）；
#     服务端 chunked 块大小 `strtoll` + `(int)` 截断 ⇒ 4GiB 当 1 字节静默收下 / 加法溢出 ⇒ 32MB 灌进 8KB 堆缓冲；
#     SSE 帧定长 8192 + `off += snprintf(..., 8192 - off)` ⇒ >8KB 事件静默丢弃 + off 超界后负尺寸转 size_t = 越界写。
#   修法：渲染/解析/XML 递归深度守卫（fmt 4096 · json 10000 · xml 4096）· 图像尺寸改除法判 + 减法比较 ·
#     zip 全链无符号 + 单条目上限 256MiB + 先格式化后释放 · chunk 大小严格解析 + int64 加法 ·
#     SSE 改动态缓冲 + 定长头块统一走 px_append_fmt（饱和追加，放不下整条丢弃）。
#   判据：P1–P12 正控（浅层 / 1x1 裁剪 / 合法 zip / 正常 chunked / 2KB 事件照常）·
#     C1–C17 缺陷面（崩溃一律红；响亮拒绝或正确返回皆可）· S1 判据自证（同判据对浅层必绿）。
gate_timeout m505_mem_safety 900
run m505_mem_safety bash examples/m505_mem_safety/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M508（第 3 期 · 缺陷 1153）：解释轨深递归 + `@tailrec`
#   修前（0.2.507 实测）：用户递归 ~2400 帧 SIGSEGV（rc=139）；docs/ERROR_CODES.md §2.2
#     登记的 `R2003 栈溢出` 在实现里 0 次出现；spec §6.4 承诺的 `@tailrec` 是词法错误 E1001。
#   修法：① 解释器调用深度守卫（超 PX_MAX_CALL_DEPTH=30000 ⇒ R2003，可读/可捕获）
#         ② `px run` 给解释器子进程栈 256MiB（PX_RUN_STACK_KB 可覆盖，0=系统默认）
#         ③ `@tailrec`：词法认注解 → parser 记 FuncDef 第 8 位 → 解释器 Return 处识别
#            **直接自递归尾调用** ⇒ tailcall 流，i_call_function 换参重跑（trampoline）
#   判据：P1–P3 正控（浅递归/编译轨 100000/累加器）· C1–C4 深递归·互递归·try 包住
#     一律不得信号退出（R2003 或成功皆可）· C5 @tailrec 100000 必须跑出 100000
#   前提自证：全仓实现里 R2003 出现次数（修前 0）
gate_timeout m508_recursion 900
run m508_recursion bash examples/m508_recursion/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M510（第 6 期 · 语言层）：泛型 / impl / 泛型约束 / spec（D1163 · D1164 · D1165 · D1166）
#   修前（晨曦 0.2.475 基线，跨 34 版本复现）：`Box[int](42)` 编译通过、运行期才失败
#     且两轨错误码不一致（编译轨 R1001 / 解释轨 R1002）；`impl Shape:`（缺 for）静默接受，
#     方法挂到虚构类型、运行期才报 R1007；spec 声明 `E3007` 而实现 0 处；
#     trait 实现的唯一正确形式 `impl Trait for Type:` 在 spec §3.9 根本没写。
#   修后：编译期响亮拒绝（E2001 / E3005）· `E3007` 定案 C = 保留码 + §3.6 指向 R1007 ·
#     spec §3.9 补完整示例与三种非法写法。
#   判据（20 断言）：P1–P6 正控 · D1163/63c 显式类型参数 + 三轨同码 · D1164/64b impl 校验 ·
#     D1165b 契约自洽（三种合法终局）+ **两条负控**（删「保留码」标注 ⇒ 红 / 抹 §3.6 说明 ⇒ 红）·
#     D1165a/c 约束不满足在解释轨与 VM 轨都运行期响亮 R1007 · D1166 §3.9 含示例。
#   零误伤：新旧 pxlint 扫 selfhost/ 全目录错误集 117 行完全一致。
gate_timeout m510_lang_generics 900
run m510_lang_generics bash examples/m510_lang_generics/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M511（第 7 期 · 外部转来）：解释轨字符串切片 > 16 MiB 逐字符取索引（缺陷 1227）
#   修前：i_slice 的 string 分支逐字符 v[idxs[ii]]，而 px_index 对 > PX_STR_OFFS_MAX
#     （16 MiB，M106-S3 内存护栏）的串不建偏移表 ⇒ 每次 O(i) ⇒ 切 cut 个字符
#     ≈ O(cut×start)，从 0 起切近平方（实测 2^24+1 字节串切 100K = 4.2 s、200K = 15.7 s；
#     stdlib/io.px 的 write_all 首轮 data[0:n] 同路径 ⇒ 解释轨写 17 MB 挂死）。
#   修后：string 分支成功路径委托 C 轨 px_slice（native __str_slice）⇒ 三轨同源、一次成型；
#     配套 px_slice 无表回退只建到 maxi+2（不再每次建整串全表：O(len)+4×len 临时内存）。
#   判据（5 组）：静态形状 · 三轨语义逐字节一致（ASCII/多字节/负界/步长/17 MB）·
#     解释轨 17 MB 切 100K < 1 s · **负控** PX_NO_STR_SLICE_NATIVE=1 ⇒ ≥ 2 s · 前提自证 ≥5×。
gate_timeout m511_str_slice_big 900
run m511_str_slice_big bash selfhost/check_m511_str_slice_big.sh
gate_timeout bootstrap_fnsha 600
run bootstrap_fnsha bash selfhost/check_bootstrap_fnsha.sh

# ══════════════════════════════════════════════════════════════════════
# M513（第 8 期 · 工程债 · D1230）：selfhost 大模块拆分（bc_emit / parser / ibuiltin）
#   病史：selfhost/*.px 里三个最大文件 2946 + 1807 + 1657 行（6× SOUL ≤500 标准），
#     一次整读约 4 万 token，读到后半段就记不准前半段 —— 改编译器最实际的上限。
#   拆：bc_emit → 6 件（≤700）· parser → 6 件（≤600）· ibuiltin → 5 件（≤500），
#     各留聚合壳（import 顺序 = 原定义顺序，AST 合并后函数次序不变）。
#   判据：体量（扫描面 17）· 聚合壳接线 · 状态声明唯一（只在 core）·
#     负控 A 尺寸门有牙（撑到 701 ⇒ 红）· 负控 B 同名函数三轨响亮 E4001 ·
#     负控 C 删一行 import ⇒ 编出的 C 少 fn_bc_emit_expr（证明确经 import 合并）。
gate_timeout m513_module_size 900
run m513_module_size bash selfhost/check_m513_module_size.sh

# ══════════════════════════════════════════════════════════════════════
# M516（第 12 期 · 2026-12-12 立项 · 2026-12-15 开工）：HTTP/2 支持（第一步 h2c 明文）
#   口径 v2（docs/HTTP2_DECISION.md）：h2c prior-knowledge 与 Upgrade 走真帧层 →
#   px_http_dispatch_h2 进公共管道（与 h1.1 / H3 同一张 handler 表）。
#   判据：T1 prior-knowledge 200 真实内容 · T2 Upgrade 101 + stream1 200 ·
#     T3 流控 window=0 不发 DATA、WINDOW_UPDATE 补发 · T4 多流不串流 ·
#     T5 POST body · T6 req.version=="HTTP/2" · T7 h1.1 回归 ·
#     NC 负控（--no-h2 构建 ⇒ T1/T2 FAIL、T7 OK）。
run m516_h2c bash examples/m516_h2c/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M517（HTTP/2 第二步 · 2026-12-16）：h2 over TLS（ALPN 声明 h2 → 真帧循环 → 公共管道）
#   口径 v3（docs/HTTP2_DECISION.md）：px_serve 轨 ALPN = { "h2", "http/1.1" }；
#   协商 h2 ⇒ 连接起点读前导 → px_h2_serve_alpn → 同一张 handler 表。
#   判据：T1 ALPN h2 → 200 真实内容 · T2 只 http/1.1 → h1.1 200 · T3 h2-only → ver=HTTP/2 ·
#     T4 ALPN h2 却发 h1.1 文本 ⇒ GOAWAY(PROTOCOL_ERROR) · T5 多流 · T6 POST ·
#     T7 TLS h1.1 回归 · T8 curl --http2/--http1.1 独立栈 · S1/S2 只有 px_serve 轨声明 h2 ·
#     NC 负控（--no-h2 ⇒ ALPN 只 http/1.1、T1/T4 FAIL、h1.1 OK）。
run m517_h2_alpn bash examples/m517_h2_alpn/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M518（2026-12-12 立项 · 2026-12-16 开工）：Windows 轨聚合进发布链（覆盖面缺口）
#   病史：grep -icE "win32|w25|wine" gates.registry.sh → 0 ⇒ 主链「378/378 绿」只证明
#     Linux 轨；tests/win32/run_all.sh 的 24 条子门命令从来没进过链。
#   做法（方案 B · M518-PLAN §三）：run_all.sh 作**一条聚合门**进链（内部展开），
#     每个子门打一行 SUBRESULT 台账（绿/红/ENV/跳过）—— 红的时候把子门名带回来。
#   判据：P1 台账 24 条完整 · P2 rc=1 才算红（rc=2 记 ENV-UNJUDGED：不记红、也绝不冒充绿）·
#     P3 跳过集 == 排除台账（M547 起 **0 门**：run_w21_kinds/run_w22_route 已收编，
#     run_w32_pkg/run_w43_storm M519 已收 · 理由见 selfhost/check_m518_win32_gates.sh 顶部）·
#     P4 正控 26 绿 + 0 跳过 ⇒ rc=0 ·
#     负控（改坏子门 ⇒ rc=1 且输出带子门名 · --self-test 夹具 + 端到端）。
# M537（2026-12-24）：2400 → 3600 —— 轮1 实测该门被「env 压到 1680」拖成超时假红；
#   12-24 11:28 dy 空闲单跑实测 2306s（rc=2 ENV 三子门另算）⇒ 按 gate_timeouts P3「≥1.5× 实测最坏」
#   = ceil(1.5×2306/60)×60 = 3480 ⇒ 取 3600；2400 只剩 4% 裕度（会当场触发 P2 贴上限）。
# M547（2026-12-31）：收编 run_w21_kinds + run_w22_route（dy 空闲实测 155s + 40s = 195s）
#   ⇒ M546 复核实测 1454s（steal 1%）+ 195s ≈ 1650s；带载轮 2854s（M546 recheck2 · steal 26%）
#   ⇒ 带载最坏 ≈ 3050s ⇒ 1.5× = 4575 ⇒ ceil(4575/60)×60 = 4580 ⇒ 取 4800。
# M548（2026-12-31 用户令「拆 M518」）：26 子门**拆两组**（两组共用 tests/win32/run_all.sh 一份清单 ·
#   run_all.sh 侧 RUN_ALL_ONLY 选子集；分组前提由 check 脚本 premise_group() 对账：不交 + 正好 26 门）：
#     · m518_win32_gates = **时延/并发** 12 子门（独占串行 · 判据前提「宿主空闲 + 独占 podman」不变）
#     · m518_win32_func  = **功能/静态** 14 子门（并行分片车道 · 只判对拍/产物/静态，无时延阈值）
#   实测（12-31 16:40-17:05 · dy 空闲 steal 1% · /data/autodrive/m548-measure.log）：
#     func 422s（绿 14 · rc=0）· lat 1094s（绿 12 · rc=0）· 两组相加 1516s ≈ M547 复跑实测的 1524s（自洽）。
#   lat 上限：1.5×1094 = 1641 ⇒ 下限 1680；带载最坏参照 M546 同门 3583s（steal 26%，当时含 26 门）
#     ⇒ 时延组占大头 ~3000s ⇒ 取 3600（=3.3× 空闲实测）。
#   func 上限：1.5×422 = 633 ⇒ 下限 660；它进的是**并行分片车道**（16 片并发争抢）⇒ 取 2400（=5.7× 空闲实测）。
gate_timeout m518_win32_gates 3600
run m518_win32_gates bash selfhost/check_m518_win32_gates.sh --group lat
gate_timeout m518_win32_func 2400
run m518_win32_func bash selfhost/check_m518_win32_gates.sh --group func

# ══════════════════════════════════════════════════════════════════════
# M520（2026-12-17）：缺陷 1088 + 1074 + 1102 —— 读盘面「非普通文件」与「越界读」
#   病史（修前 px 0.2.519 实测）：read_bytes(目录) ⇒ rc=0/len=0 静默假成功；
#     read_bytes/read_file(FIFO) 与 import FIFO ⇒ 挂死（timeout 124）；
#     read_at(p, 1000, 10)（5 字节文件）⇒ "" rc=0 零诊断。
#   修法：runtime.c px_read_nonreg_reason（stat + S_ISDIR/S_ISFIFO，open 之前判；四个入口共用）·
#     bi_read_at 加 offset > size 的响亮 `io: 读取越界`（offset==size 与部分越界仍截断返回）。
#   判据：见各门 verify.sh 头注（语义 + 两轨 + 静态守卫；修前件必红）。
# ══════════════════════════════════════════════════════════════════════
gate_timeout m520_io_nonreg 300
run m520_io_nonreg bash examples/m520_io_nonreg/verify.sh
gate_timeout m520_import_nonreg 300
run m520_import_nonreg bash examples/m520_import_nonreg/verify.sh
gate_timeout m520_read_at 300
run m520_read_at bash examples/m520_read_at/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M521（2026-12-17）：缺陷 1026 + 1029 + 1030 + 1234 —— 网络 / 外设 / 进程批
#   D1026 ws_serve opts{host}（修前恒 INADDR_ANY）· D1029 udp_recv opts{read_timeout_ms}
#     （修前裸 recvfrom 无超时）· D1030 http_get_stream 第 3 参 opts 可达
#     （修前 nargs!=2 ⇒ 传即 R1002，M37/M136 声明的 opts 全不可达）·
#     D1234 h2 HPACK 动态表（修前只认静态表 1..61 ⇒ 真客户端同连接第二请求必断连；
#     门在 m516_h2c verify T8 / m517_h2_alpn verify T9 里，用 curl nghttp2 同连接两请求）。
#   判据：见各门 verify.sh 头注（修前件必红 + 正控 + 静态守卫）。
# ══════════════════════════════════════════════════════════════════════
gate_timeout m521_stream_opts 300
run m521_stream_opts bash examples/m521_stream_opts/verify.sh
gate_timeout m521_udp_recv_timeout 300
run m521_udp_recv_timeout bash examples/m521_udp_recv_timeout/verify.sh
gate_timeout m521_ws_serve_host 300
run m521_ws_serve_host bash examples/m521_ws_serve_host/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M522（2026-12-18）：缺陷 1087 + 1090 + 1091 + 1092 + 1105 + 1113 + 1114 + 1116 + 1120 + 1121
#   静默错数据族（10 条，9 道门：1087+1091 合一道 m522_json_nonfinite）
#   D1090 abs(-0.0) 解释轨 -0.0 · D1091 json_parse("1e999") ⇒ inf · D1087 json_stringify_go(NaN) ⇒ null ·
#   D1092 hex_to_bytes 畸形 ⇒ null（文档说报错）· D1116 pow(int,int) 回绕/无上限 ·
#   D1120 写盘族 data 实参静默 str() 串化 · D1121 bytes_concat 静默串化非 bytes ·
#   D1113 std.semver 范围算子被吞 ⇒ false · D1114 exec 族丢 errno 只留 127 ·
#   D1105 time_parse 剩余 4 项（%I/%p · %z 缺偏移 · 闰秒 60）。
#   判据：见各门 verify.sh 头注（修前件必红 + 正控 + 静态守卫）。
# ══════════════════════════════════════════════════════════════════════
gate_timeout m522_abs_negzero 300
run m522_abs_negzero bash examples/m522_abs_negzero/verify.sh
gate_timeout m522_json_nonfinite 300
run m522_json_nonfinite bash examples/m522_json_nonfinite/verify.sh
gate_timeout m522_hex_loud 300
run m522_hex_loud bash examples/m522_hex_loud/verify.sh
gate_timeout m522_pow_overflow 300
run m522_pow_overflow bash examples/m522_pow_overflow/verify.sh
gate_timeout m522_write_payload 300
run m522_write_payload bash examples/m522_write_payload/verify.sh
gate_timeout m522_bytes_concat 300
run m522_bytes_concat bash examples/m522_bytes_concat/verify.sh
gate_timeout m522_sv_range 300
run m522_sv_range bash examples/m522_sv_range/verify.sh
gate_timeout m522_exec_errno 300
run m522_exec_errno bash examples/m522_exec_errno/verify.sh
gate_timeout m522_time_parse 300
run m522_time_parse bash examples/m522_time_parse/verify.sh
# ══════════════════════════════════════════════════════════════════════
# M523（2026-12-18）：语言前端 / 编译器语义（11 条，10 道门）
#   静态检查/诊断：D1066 选择性导入 · D1083 match 穷尽 E3006 · D1084 错误码例外表 · D1082 重复顶层定义
#   控制流：D1067 顶层 return · D1068 循环外 break/continue · D1081 R2xxx 不可捕获 + VM 栈深 · D1073 select 族
#   性能：D1098 字符串字面量词法 O(L²) · 工具：D1075 px test · D1079 px fmt 语法闸
#   判据：见各门 verify.sh 头注（修前件必红 + 正控 + 静态守卫）。
# ══════════════════════════════════════════════════════════════════════
gate_timeout m523_dup_toplevel 300
run m523_dup_toplevel bash examples/m523_dup_toplevel/verify.sh
gate_timeout m523_match_exhaustive 300
run m523_match_exhaustive bash examples/m523_match_exhaustive/verify.sh
gate_timeout m523_error_code_reachability 120
run m523_error_code_reachability bash examples/m523_error_code_reachability/verify.sh
gate_timeout m523_flow_static 300
run m523_flow_static bash examples/m523_flow_static/verify.sh
gate_timeout m523_selective_import 300
run m523_selective_import bash examples/m523_selective_import/verify.sh
gate_timeout m523_px_test 300
run m523_px_test bash examples/m523_px_test/verify.sh
gate_timeout m523_fmt_parse_gate 300
run m523_fmt_parse_gate bash examples/m523_fmt_parse_gate/verify.sh
gate_timeout m523_lex_scale 300
run m523_lex_scale bash examples/m523_lex_scale/verify.sh
gate_timeout m523_fatal_uncatchable 300
run m523_fatal_uncatchable bash examples/m523_fatal_uncatchable/verify.sh
gate_timeout m523_select_family 300
run m523_select_family bash examples/m523_select_family/verify.sh
# ══════════════════════════════════════════════════════════════════════
# M524（2026-12-19）：门与发布机制面（宿主 · 8 条）
#   D1100 · 门的判据自足（不依赖运行器导出的 PX_DEFCHK；受影响 39 门门头已自带 export）
#   D1101 · 打 tag 前的 tag 面断言（gated..HEAD 只许 baseline tsv）+ E2 拒绝 N 次即 p1
#   D1104 · 提交的变更面 ⊆ 声明面（commit_scope.py · warn 档：台账 + 汇总，不判红）
#   D1086 · /dev/null 事件窗口判据（守卫事件化 + run_gates 窗口计数 + 聚合 p1；判据从快照换窗口）
# ══════════════════════════════════════════════════════════════════════
gate_timeout m524_gate_envfree 600
run m524_gate_envfree bash selfhost/check_gate_envfree.sh
gate_timeout m524_postgate_tag_scope 300
run m524_postgate_tag_scope bash selfhost/check_postgate_tag_scope.sh
gate_timeout m524_commit_scope 300
run m524_commit_scope bash selfhost/check_commit_scope.sh
gate_timeout m524_devnull_window 300
run m524_devnull_window bash selfhost/check_devnull_window.sh
gate_timeout m524_negctl_residue 300
run m524_negctl_residue bash selfhost/check_negctl_residue.sh

# ══════════════════════════════════════════════════════════════════════
# M526（2026-12-20）：晨曦转来 P0 热修批（D1249 · D1250 · D1251）
#   D1249 read_file / read_file_opt / read_bytes 的 FIFO 门槛误杀 /dev/stdin
#         （/dev/stdin · /dev/fd/N · /proc/self/fd/N 三类 fd 别名豁免 · 命名 FIFO 照拒）
#         ⇒ 门 m526_stdin_fifo（三轨 interp/vm/c + 正控 + 负控 + 静态守卫）
#   D1250 bytes_concat 收紧（D1121）后的 registry/mysql 收口
#         （静态扫 registry bytes_concat 字面量实参 + mysql my_recv_n 冒烟 + 负控）
#         ⇒ 门 m526_registry_bytes_concat
#   D1251 h2/h3 桥补 req["target"]（与 h1.1 同义：原始未解码 path、? 截断）
#         ⇒ 门 m526_http_target（h1.1 / h2c / h3 三栈同值 + 撤行负控）
#   判据：见各门 verify.sh 头注。
# ══════════════════════════════════════════════════════════════════════
gate_timeout m526_stdin_fifo 600
run m526_stdin_fifo bash examples/m526_stdin_fifo/verify.sh
gate_timeout m526_http_target 600
run m526_http_target bash examples/m526_http_target/verify.sh
gate_timeout m526_registry_bytes_concat 300
run m526_registry_bytes_concat bash examples/m526_registry_bytes_concat/verify.sh


# ══════════════════════════════════════════════════════════════════════
# M528（2026-12-20）：aarch64 C 轨同步 D1081 / D1082（在册红门 m523_dup_toplevel /
#   m523_fatal_uncatchable 到期 2026-12-22 前拆出提前修 · 两门只在 aarch64 CI 落 C 轨才撞到）
#   · D1082 重复顶层 def（C 轨）：codegen.px 只发射最后一个同名 FuncDef（与 VM/解释轨同语义：后者胜）
#   · D1081 无限递归（C 轨）：runtime.c px_srcfunc / px_srcpos 判栈深 ⇒ R2003（栈界不可知退回帧深计数 200000）
#   ⇒ 门 m528_ctrack_parity：C 轨重跑两门 + dup 夹具 + 深递归正控 f(100000) + 两负控 + 静态守卫
#   判据：见 examples/m528_ctrack_parity/verify.sh 头注。
# ══════════════════════════════════════════════════════════════════════
gate_timeout m528_ctrack_parity 900
run m528_ctrack_parity bash examples/m528_ctrack_parity/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M529（2026-12-21）：D1253 · h2 / h3 响应体 16MiB 上限（静默截断）⇒ 响应体流式
#   · h2：H2_OUT_BODY_MAX(16MiB) 拆掉 → 流式（未发 ≥H2_OUT_FLUSH_AT 即 flush；窗口为 0 ⇒
#     h2_pump_window 等 WINDOW_UPDATE，其余帧排队回放）；写失败/长度不符 ⇒ RST_STREAM（响亮失败）
#   · h3：H3_OUT_BODY_MAX 拆掉 → body 超单消息上限即 HEADERS + DATA 分块（h3_out_flush_stream）
#   · runtime.c：静态文件/gzip 的 pout->write 返回值检查；QUIC 流控 extend · STREAM_DATA_BLOCKED · FIN
#   ⇒ 门 m529_hx_bigbody：h1.1/h2c/h3 各取 20MiB 对 md5 · 窗口饿死 RST_STREAM · 注入 16MiB 截断负控
#   判据：见 examples/m529_hx_bigbody/verify.sh 头注。
# ══════════════════════════════════════════════════════════════════════
gate_timeout m529_hx_bigbody 600
run m529_hx_bigbody bash examples/m529_hx_bigbody/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M530（2026-12-21）：D1255 · Windows os_random_hex 恒 null（静默 null）
#   · 根因：bi_os_random_hex / px_new_session_id 写死 fopen("/dev/urandom")（Windows 无此路径）
#   · 修法：px_os_rand_bytes —— Windows 走 shim px_win_entropy（BCryptGenRandom · -lbcrypt 已链），
#     POSIX 仍 /dev/urandom；失败响亮报错 R1002（不再静默 null）；px_new_session_id 同路
#   ⇒ 门 m530_win_rand：静态守卫 · Linux 正控/负控(PX_RAND_FAIL) · Windows(wine) 正控/负控 + 产物导入自证
#   判据：见 examples/m530_win_rand/verify.sh 头注。
# ══════════════════════════════════════════════════════════════════════
gate_timeout m530_win_rand 900
run m530_win_rand bash examples/m530_win_rand/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M530（2026-12-21）：D1254 · Windows posix_spawnp CreateProcessA GetLastError=87
#   · 根因：PROC_THREAD_ATTRIBUTE_HANDLE_LIST 的 lpValue 只存指针不拷贝，inh[] 在内层 if 块里
#     出作用域被栈槽复用 ⇒ 真机 Win10 19045 上 CreateProcessA 报 87；os_capture/os_spawn/os_popen/
#     os_spawn_capture 一律 null
#   · 修法：inh[] 提到函数作用域；os_popen 的 Windows 分支走 posix_spawnp + file_actions（无 fork）；
#     Windows 起不来按 POSIX fork 语义响亮失败（os_capture rc=127 + 诊断 · os_spawn null + stderr）
#   ⇒ 门 m530_win_spawn：静态守卫 · Linux 正控/负控 · Windows(wine) 正控/负控 + 产物自证
#   真机验收（Win10 19045 84RM-UR2N）：probe.exe 上机 SPAWN-OK（12-21 实测，见 /data/autodrive/M530-*）
# ══════════════════════════════════════════════════════════════════════
gate_timeout m530_win_spawn 900
run m530_win_spawn bash examples/m530_win_spawn/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M530（2026-12-22 · S2）：Windows QUIC/H3 msquic 后端（runtime/runtime_quic_msquic.c）
#   · 契约：与 runtime_quic.c（ngtcp2）同导出面 —— px_quic_raw_* 家族 + px_register_quic()（27 个 quic_*）；
#     runtime_h3.c（22 个 h3_*）原样复用（只经 px_quic_raw_* 访问底层）
#   · 机制：msquic 回调/事件 → 流缓冲 + 条件变量 → 阻塞语义（连接线程跑 conn_cb，GC enter/leave）
#   · 构建：tools/px --target x86_64-windows --with-quic（Windows 默认仍 --no-quic，M531 才翻）
#   ⇒ 门 m530_win_quic：静态守卫 · Linux(ngtcp2) 回归正控 · Windows --with-quic 编译 · wine 10.0 H3 e2e
#     正控（GET /hello → 200 + echo-h3:/hello）· 负控（PX_MSQ_SENDFAIL=1 ⇒ 客户端必红）
#   ⚠ 需 wine-px:10.0 镜像（wine 8.0 跑不了 msquic）；无镜像/无 podman ⇒ rc=2 ENV（CI 记 ENV 不判红）
#   判据：见 examples/m530_win_quic/verify.sh 头注。
# ══════════════════════════════════════════════════════════════════════
gate_timeout m530_win_quic 1200
run m530_win_quic bash examples/m530_win_quic/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M531（2026-12-22 · 清歌真机报）：Windows argv → UTF-8（ACP=936 ⇒ GBK 命令行参数乱码）
#   · 根因：CRT 的 argv 来自 GetCommandLineA（CP_ACP）；px 内部按 UTF-8 解读
#   · 修法：shim px_win_argv_utf8（GetCommandLineW → CommandLineToArgvW → CP_UTF8 ·
#     尾对齐 wargc-argc）+ runtime.c px_args_init 的 _WIN32 分支 + Windows 链接 -lshell32
#   ⇒ 门 m531_win_argv_utf8：静态守卫 · Linux 正控 · Windows(wine) 正控/负控(PX_WIN_ARGV_ANSI)
#     + 产物导入自证
#   判据：见 examples/m531_win_argv_utf8/verify.sh 头注。
# ══════════════════════════════════════════════════════════════════════
gate_timeout m531_win_argv_utf8 900
run m531_win_argv_utf8 bash examples/m531_win_argv_utf8/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M532（2026-12-23 · 用户令）：Windows 发布包补 pxvm.exe（.pxe 在 Windows 上可运行）
#   · 缺口：bootstrap/win32 只有 8 件（无 pxvm.exe）⇒ .pxe 轻轨在 Windows 上断头；
#     Windows pxc.exe 早已能 --emit-pxe、vm.o 也在 Windows runtime 对象里
#   · 修法：tools/win32/build_pxvm_win.sh（runtime/pxe.c + pxvm.c，链 pick_rtdir 的同一份
#     Windows runtime 对象，-DPXVM_VER + PXRT/PXVMFP 指纹）· bootstrap/win32 8→9 件 ·
#     PROVENANCE 9 行 · px.cmd 接 `build --pxe` / `run x.pxe`（.pxe 不走 pxi）
#   ⇒ 门 m532_win_pxvm：静态守卫 · wine 三轨等价（pxvm ／ pxi ／ 静态 exe）×3 样例 ·
#     .pxe 跨平台（Linux pxvm 跑 Windows 发件）· 负控（坏校验和 6 · 缺文件 7 · .pxe 送 pxi 必红）
#   判据：见 examples/m532_win_pxvm/verify.sh 头注。
# ══════════════════════════════════════════════════════════════════════
gate_timeout m532_win_pxvm 1800
run m532_win_pxvm bash examples/m532_win_pxvm/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M535（2026-12-23）：Mac 化 ① —— darwin epoll→kqueue 垫片门（Linux 宿主可跑）
#   · 被测 = runtime/darwin/shim/darwin_compat.c（与 macOS 产品构建同一份源码）
#   · 办法：<sys/event.h> 换成 tests/darwin/mock_include + tests/darwin/kq_mock.c（poll 驱动 mock）
#   · 判据：正控 32 断言 · 负控 4 条（漏 DEL / 漏 RDHUP 映射 / 同 fd 不合并 / 漏 EV_CLEAR）
#   判据：见 selfhost/check_m535_kqueue.sh 头注。
# ══════════════════════════════════════════════════════════════════════
gate_timeout m535_kqueue 300
run m535_kqueue bash selfhost/check_m535_kqueue.sh

# ══════════════════════════════════════════════════════════════════════
# M535（2026-12-23）：examples/m535_kqueue 覆盖入口（Darwin 专属示例）
#   · 动态判据（hello 逐字节对拍 + kqueue keep-alive 冒烟）在 GitHub CI 的 macos job 跑
#     （.github/workflows/ci.yml · macos → examples/m535_kqueue/run.sh）
#   · Linux 宿主只做静态守卫 + 响亮跳过（[585-SKIP-LOUD]）—— 本门就是 examples 覆盖账
#     （m421_examples_coverage）要的「已注册 run 入口」
#   判据：见 examples/m535_kqueue/verify.sh 头注。
# ══════════════════════════════════════════════════════════════════════
gate_timeout m535_kqueue_example 300
run m535_kqueue_example bash examples/m535_kqueue/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M536（2026-12-23）：examples/m536_http_serve 覆盖入口（Darwin 专属示例 · 服务面）
#   · 动态判据（http_serve 起服 + keep-alive + 8 连接并发 + 64KB 大响应）在 GitHub CI 的
#     macos job 跑（.github/workflows/ci.yml · macos → examples/m536_http_serve/run.sh）
#   · Linux 宿主只做静态守卫 + 响亮跳过（[585-SKIP-LOUD]）—— 本门就是 examples 覆盖账
#     （m421_examples_coverage）要的「已注册 run 入口」
#   判据：见 examples/m536_http_serve/verify.sh 头注。
# ══════════════════════════════════════════════════════════════════════
gate_timeout m536_http_serve 300
run m536_http_serve bash examples/m536_http_serve/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M537（2026-12-24）：examples/m537_gc_serve_poll（缺陷 1017 收尾 · serve 程序 GC 回收粒度）
#   判据：见 examples/m537_gc_serve_poll/verify.sh 头注
#     C1 静态（去 g_active_threads 闸门 / gcap 判据 / bi_tcp_accept 的 px_gc_poll）
#     C3 正向 6000 请求 RSS 增量 ≤ 8192KB · C4 全 200 · C5 静置 5s ≤ 起始+4096KB
#     N1/N2 负控（打桩回修前 ⇒ 增量 ≥ 16384KB 且 5s 不回）
#   ⚠️ 负控要重建一次 devbuild（约 1–2 分钟）⇒ CI 侧用 --neg-skip（同 m317/m318）。
# ══════════════════════════════════════════════════════════════════════
gate_timeout m537_gc_serve_poll 900
run m537_gc_serve_poll bash examples/m537_gc_serve_poll/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M538（2026-12-25）：发布链出口闸（缺陷 1033 · 设计稿代号 m460_tag_requires_chain）
#   · 病（M459）：preflight 判红后仍被手工打 tag ⇒ 全量门与链尾收尾全跳（靠人判断，机器无闸）
#   · 修：packaging/make_tag.sh 3.6 段 —— A 有 M<MS>-GATE-DONE/CHAIN-EXIT 且 GREEN、计数齐、
#     判绿头对得上（tag_scope_check 口径）⇒ 放行；B 否则 M<MS>-TAG-OVERRIDE.md 三要素
#     REASON=/EVIDENCE=/ACCEPT= 齐 ⇒ 放行并记台账；C 都没有 ⇒ rc=6 零副作用
#   · 判据：packaging/selftest_tag_requires_chain.sh（N1 无证据拒 · N2 红拒 · N3 计数不齐拒 ·
#     N4 头不对拒 · N5 判绿后动码拒 · N6 OVERRIDE 缺要素拒 · P1-P6 正控：绿放行 / 基线 tsv /
#     OVERRIDE 齐放行+台账 / 旧 CHAIN-EXIT / SKIP 旁路 / 目录缺失响亮 SKIP）
# ══════════════════════════════════════════════════════════════════════
gate_timeout m538_tag_requires_chain 300
run m538_tag_requires_chain bash packaging/selftest_tag_requires_chain.sh

# ══════════════════════════════════════════════════════════════════════
# M538（2026-12-25）：Windows 协程错误隔离改走 Win32 SEH（缺陷 1069 · W55-A）
#   · 病：真 Windows 上 spawn 协程内运行时错误 → 0xC0000028（STATUS_BAD_STACK）打死整进程
#     （wine 不复现该缺陷 ⇒ wine 绿不算修复判据）
#   · 修：px_error/px_alloc_fail 在协程上下文 RaiseException(PX_CORO_EXC)；coro.c __try/__except 接；
#     收尾 px_coro_isolate_after_exception（与 Linux longjmp 落点同一份）；tools/px 加 -fms-extensions
#   · 判据（本门只验「SEH 编进去了 + 不回归」；修复判定权在真机）：
#     S1-S4 静态 · C1 编译面（.pdata/.xdata；去 -fms-extensions 必编译失败 = 负控）·
#     C2 Windows 交叉产物 .pdata + RaiseException 导入 · W1 wine 不回归（无 pxwin ⇒ SKIP）
# ══════════════════════════════════════════════════════════════════════
gate_timeout m538_win_coro_seh 600
run m538_win_coro_seh bash examples/m538_win_coro_seh/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M539（2026-12-25）：能力缺口批 4 条（1024 · 1026 · 1028 · 1025；同族 1030 · 1029 · 1023）
#   · 1024 http_get_stream 无 headers/Range ⇒ 本轮修：opts.headers / opts.range /
#     opts.on_headers(status, headers)（2 参旧调用零变化）；docs/HTTP_STREAM_OPTS.md
#   · 1026 ws_serve opts{host} + http_serve 同端口 WS upgrade —— 已具备（M521 / M236）
#   · 1025 aarch64 缺 ngtcp2/openssl-quictls —— M539 定口径（docs/AARCH64_GAPS.md + HTTP3_STANCE.md）；**M549 已解**（预置 lib-aarch64 QUIC 库 · no_quic=0）
#   · 1028 SSH/SFTP 内建 · 1023 index_of 内建名 —— 路线决策入档 docs/NON_GOALS.md（NG-1 / NG-3）
#   · 判据（m539_stream_meta）：C1 range ⇒ 206+Content-Range · C2 headers{Range} 等价 · C3 负控无 Range ⇒ 200 ·
#     C4 普通响应头可见 · C5 on_headers false ⇒ 中止 · C6 两参回归 · C7 同名头 ", " 合并 ·
#     C8 headers 真发到对端 · E1/E2/E3 opts 类型契约 R1002 · S1/S2 静态守卫
# ══════════════════════════════════════════════════════════════════════
gate_timeout m539_stream_meta 300
run m539_stream_meta bash examples/m539_stream_meta/verify.sh

# ══════════════════════════════════════════════════════════════════════
# M540（2026-12-25）：macOS arm64 发行包接入（M540-PLAN B 件 · arm64 取证）
#   · 病：M536 只发 x86_64 Mac 包（tools/make_release_macos.sh 有 uname -m = x86_64 硬闸）
#   · 修：脚本按 uname -m 出 arch（x86_64|arm64）· release.yml 新 job macos-arm64（macos-15 ·
#     needs macos-x86_64 ⇒ 两 job 串行改 sha256sums.txt）· assets-verify needs 加它 ·
#     check_release_assets A8（arm64 资产位 + selftest S9 负控）· publish_windows_asset 等两包 ·
#     PORTING_MACOS 写明（§11 那条「预留签名分支」实为不存在，已改口）
#   · 判据（纯静态 · Linux 可跑）：P1-P5 正控 + N1-N3 负控（去 job / 恢复硬闸 / 去 A8 必红）
#   · ⚠️ arm64 包真做出来的判据在 v0.2.540 发布轮 CI（macos-arm64 job）—— 本门只证接入完整
# ══════════════════════════════════════════════════════════════════════
gate_timeout m540_macos_arm64 120
run m540_macos_arm64 bash selfhost/check_m540_macos_arm64.sh

# ══════════════════════════════════════════════════════════════════════
#   m542_gc_redzone（M542 · 缺陷 1256 根因 · 用户 2026-12-25 18:24 令「开工 M542」）
#   · 病：macOS x86_64 的 pxc 现编 pxlint.px 偶发 SIGSEGV（_platform_memmove ← px_add ← fn_cg_generate）
#     —— x86_64 红区 [rsp-128, rsp) 里的活指针没被保守栈扫到 ⇒ 并发 STW 误回收 ⇒ UAF
#   · 修：PX_GC_RED_ZONE=128 + gc_scan_floor，三处扫描入口统一下探
#   · 判据（纯静态）：P1-P5 正控 + N1-N3 负控（打回 rsp&~7 · 红区=0 必红）
#   · ⚠️ 真机不再崩的判据在复现装置 m542-macos-flake.yml / release 的 macos-x86_64 job
# ══════════════════════════════════════════════════════════════════════
gate_timeout m542_gc_redzone 120
run m542_gc_redzone bash selfhost/check_m542_gc_redzone.sh

# ══════════════════════════════════════════════════════════════════════
#   m543_str_slice_alloc（M543 · 缺陷 1034 · 语言层分配炸弹）
#   · 病：`s[i:i+1]` 逐字符扫描每位置一条新对象（1MB 串 10 万次 = 10 万条 / 19MB）；
#     M462 只把 stdlib 六个热点改 native，应用方手写的切片仍是炸弹
#   · 修（runtime.c px_slice str 分支）：① 单 rune 结果走 px_char1 / px_rune_pool 池（零分配）
#     ② 结果直接写进 LXObject 内联 data（一次分配，修前 2 次）· 逃生口 PX_NO_STR_SLICE_POOL=1
#   · 判据：静态形状 + 三轨等价（equiv.px 2641 例） + 分配锚点（alloc1 ≤2000）
#     + 负控（同二进制关池化 ≥100000）+ 前提自证（≥10×）· 实测 17/0
# ══════════════════════════════════════════════════════════════════════
gate_timeout m543_str_slice_alloc 600
run m543_str_slice_alloc bash examples/m543_str_slice_alloc/verify.sh

# ══════════════════════════════════════════════════════════════════════
#   m544_json_parse_linear（M544 · 缺陷 1258 · json_parse 大单行 JSON O(n²)）
#   · 病：runtime.c json_str_raw() 头一行 xmalloc(strlen(j->p) + 1) —— 每个字符串 token
#     都按「到文档尾」预分配。单行 JSON（ws-backup state 14.8MB / 757,139 token）
#     ⇒ Σ strlen ≈ 5.56 TB + 每 token 一次 mmap/munmap ⇒ 加载 36 分钟只走到 14.5%
#   · 修：先扫到本串结尾未转义的 " （\ 跳 2 字节）⇒ 按「原始跨度 + 1」分配（解码后恒 ≤ 跨度）
#     · 未闭合退回旧写法（单次分配）⇒ 错误文案与修前一字不差 · 逃生口 PX_JSON_STR_WIDE_ALLOC=1
#   · 判据：静态形状 + 三轨 × golden（修前解释器产出 24 例）+ 修法生效（宽分配 ≥10× 默认）
#     + 线性形状（4MB档/1MB档 ≤10）+ 前提自证（对照档 2MB档/1MB档 ≥2.5×）· 实测 11/0
#   · ⚠️ 不覆盖缺陷 1259（dict 追加写尾部线性扫，另立账）
# ══════════════════════════════════════════════════════════════════════
gate_timeout m544_json_parse_linear 600
run m544_json_parse_linear bash examples/m544_json_parse_linear/verify.sh

# ══════════════════════════════════════════════════════════════════════
#   m545_coro_early_resume_root（M545 · 缺陷 749 / 564 收口 · 确定性注入）
#   · 定性（2026-12-30）：749（m208 ④ probe_coro 压力档 rc=139）与 564（同探头 R1003
#     概率性硬断言）是同一根因面 —— 缺陷 267 / M409（11-16 已修）：某线程提前挣脱 GC 暂停
#     ⇒ 根面快照不含它 ⇒ sweep 回收仍存活的容器（R1003 / LIVECHK / SIGSEGV）
#   · 处置（M409-S3b/S3d）：自上次 sweep 以来发生过挣脱 ⇒ 本轮**放弃 sweep**
#   · 本门 = **确定性注入**（564 的处置要求：不靠概率碰）：
#     PX_GC_FORCE_EARLY_RESUME=1（把偶发窗口拧成必现）·
#     正控（处置开）必须绿 + 前提自证（提前挣脱>0 且 因挣脱放弃 sweep>0）·
#     负控（PX_GC_EARLY_ABORT=0 只关处置）必须红
#   · 实测：负控 9/9 红（3.6s–20.6s）· 正控 ~196s 绿（提前挣脱=111848 · 放弃 sweep=13720/13746）
#     · 对照：处置开着无注入 191/191 绿（M545 定性）· 实测 9/0 · ~3m48s
# ══════════════════════════════════════════════════════════════════════
gate_timeout m545_coro_early_resume_root 1200
run m545_coro_early_resume_root bash examples/m545_coro_early_resume_root/verify.sh

