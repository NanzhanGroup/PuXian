# aarch64 缺件清单（S0 实测 · M533）

> **M549（2027-01-01 · 用户令「aarch64 的 QUIC/H3 也做吧」）更新**：aarch64 已补上 QUIC/H3 静态库
> （`runtime/third_party/{openssl,ngtcp2}/lib-aarch64`）⇒ 下面的 66 名差集**已归零**，
> `no_quic=0` 是 aarch64 默认（见 `docs/NON_GOALS.md` NG-2）。
> 本文 §一/§五 的 383 vs 449 与「路线 B」决策是 **M533（2026-12-23 · v0.2.532）当时的实测与口径**，留作沿革。

> **口径**：aarch64 构建的 native 能力面与 x86_64 的差集，**除「合法缺席」（QUIC/H3，no_quic）外为空**。
> 本文是 M533 验收判据 #2 的产物；数据是 2026-12-23 实测（不是推论）。

## 一 结论

| 项 | 值 |
|---|---|
| aarch64 解释器件（v0.2.532 `bootstrap/pxi` · qemu-aarch64-static 跑）`native_symbols()` | **383** 名 |
| x86_64 同版本 `bootstrap/pxi` `native_symbols()` | **449** 名 |
| 差集（x86_64 有、aarch64 无） | **66** 名 = `quic_*` 27 + `h3_*` 39 |
| 反向差集（aarch64 有、x86_64 无） | **0** 名 |
| 源码派生（`runtime/*.c` 的 `px_set_global("…", px_native(` + `px_ffi_register("…"`） | 454 名 |
| 源码里既有 `quic_*`/`h3_*` 名 | **66**（与差集逐名一致） |

⇒ aarch64 缺的**只有 QUIC/H3 整族 66 个**，这是设计上的**合法缺席**（`no_quic=1`，见
`docs/HTTP3_STANCE.md` 与 `tools/px` 的 `--target aarch64` 自动裁剪）——**没有别的缺件**。

## 二 怎么量的（可复现）

```bash
# ① 取发布件（aarch64 引导包）
curl -sLO https://github.com/NanzhanGroup/PuXian/releases/download/v0.2.532/puxian-0.2.532-linux-aarch64-bootstrap.tar.gz
tar xzf puxian-0.2.532-linux-aarch64-bootstrap.tar.gz
# ② 同一个 M201 探针，两边各跑一遍
qemu-aarch64-static puxian-0.2.532-linux-aarch64-bootstrap/bootstrap/pxi \
    examples/m201_interp_ffi/probe/dump_symbols.px | sort > aarch64_syms.txt   # 383
./bootstrap/pxi examples/m201_interp_ffi/probe/dump_symbols.px | sort > x86_64_syms.txt   # 449
# ③ 差集
comm -13 aarch64_syms.txt x86_64_syms.txt   # 66 行，全是 quic_*/h3_*
comm -23 aarch64_syms.txt x86_64_syms.txt   # 0 行
```

## 三 一个不是缺口的差（要先说明）

源码派生 454 名比 x86_64 `native_symbols()` 的 449 名多 6 名：

`chan` · `chan_try_recv` · `mutex` · `rwlock` · `select_try` · `spawn`

它们来自 `runtime/vm.c`（VM 轨内建），**两个架构的解释器件都不含**（同在 x86_64 的 449 之内没有）。
⇒ 与 aarch64 无关，不是缺口。（VM 轨内建由 VM 引擎自己的全局表提供，`native_symbols()` 查的是
解释器/编译器链的那份表。）

## 四 差集明细（66 名）

```
h3_client_connect h3_client_open_stream h3_client_read_response h3_client_read_response_big
h3_client_read_response_stream h3_client_send_request h3_client_send_request_stream h3_conn_close
h3_conn_peer h3_conn_setup h3_conn_stats h3_frame h3_huff h3_qdec h3_qenc h3_qs_ack_inc
h3_qs_ack_sec h3_qs_close h3_qs_dec h3_qs_dec_ingest h3_qs_dec_ric h3_qs_de_len h3_qs_enc
h3_qs_enc_ric h3_qs_en_len h3_qs_ins h3_qs_krc h3_qs_open h3_qs_take_enc h3_serve_poll_stream
h3_serve_read_request h3_serve_read_request_stream h3_server_listen h3_server_listen_stateless
h3_serve_send_response h3_serve_send_response_stream h3_settings_dec h3_settings_enc h3_unhuff
quic_0rtt_rejected quic_0rtt_save quic_accept quic_close quic_close_listener quic_connect
quic_connect_0rtt quic_connect_resume quic_conn_handshake_done quic_conn_local quic_conn_path
quic_conn_resumed quic_extend_max_streams quic_h3_listen quic_listen quic_migrate quic_open_stream
quic_open_uni_stream quic_poll quic_pool_stats quic_recv quic_recv_stream quic_send
quic_send_stream quic_session_save quic_set_max_client_streams quic_streams_left
```

落这道差的是哪一处：`tools/px --target aarch64` → `no_quic=1` + 仅 `lib-aarch64` 三件
（mbedtls · sqlite3 · zlib）；`runtime_quic.c` / `runtime_h3*.c` 走 `PX_NO_QUIC` 条件编译不进 aarch64 产物。
`M201 解释器能力面`门（`examples/m201_interp_ffi/verify.sh`）已按 `no_quic=1` 从期望集里剔除 quic/h3 族 ——
CI 的 `native-arm64` job 里就在跑它（v0.2.532 CI = success）。

## 五 S2 决策：aarch64 的 QUIC/H3 ⇒ **维持合法缺席（路线 B）**

计划档 `M533-PLAN.md` §S2 有两条路线（先决策再做）：

- **路线 A**：给 aarch64 交叉编 ngtcp2 + nghttp3 + openssl(quictls) 静态库，去掉「非 x86_64 自动 no_quic」。
- **路线 B**：维持 aarch64 = no-quic，把口径写清。

**本轮定 B**。依据：

1. **现状口径是「实验性 · 不建议生产启用」**（`docs/HTTP3_STANCE.md` §一「生产启用 ❌」），
   aarch64 上 h3 的收益在这个档里最低；而 `docs/spec.md` 早已把「aarch64 因缺库裁剪 QUIC」记为设计。
2. **路线 A 的代价是真的**：仓库预置的是 `OpenSSL 3.0.9+quic`（quictls）+ ngtcp2/nghttp3 的 **x86_64** 静态库，
   没有 aarch64 预编译 ⇒ 要交叉编三件套（qemu 下 openssl ~ 小时级）、改 `tools/px` 的 aarch64 档
   （去 no_quic、加 -I/-L）、改 CI/gate/文档；且 openssl-quictls 上次被选作后端的原因之一是
   「OpenSSL 3.5 的 QUIC TLS 服务端有集成问题」（`docs/spec.md` §四）。
3. **Windows 的那条路不能照搬**：M530/M531 在 Windows 上走的是 **msquic 后端**
   （`runtime/runtime_quic_msquic.c`），该文件是 Winsock 面（`ws2ipdef.h` 等）⇒ 要拿它跑 Linux arm64
   得先做移植，不是现成可用的第三路线。

**何时重排路线 A**：当 H3 从「实验性·不建议生产启用」转正（`docs/HTTP3_STANCE.md` §四前置条件满足），
或出现「aarch64 上必须 H3」的实需 —— 二者都没有之前不排。

## 六 S4 · qemu-aarch64 台架对拍（v0.2.532 件 · 2026-12-23 实测）

台架：`qemu-aarch64-static`（本机）+ v0.2.532 aarch64 引导包的 `bootstrap/pxc` · `bootstrap/pxvm` ·
`bootstrap/pxi`，对 x86_64 同版本 `bootstrap/*`。

| 对拍项 | 结果 |
|---|---|
| `pxi` 跑 `examples/m201_interp_ffi/probe/zlib_roundtrip.px` | 两端输出**逐字节一致**（crc=891568578 · back=hello 普贤 · hex=a1b2）· rc 均 0 |
| `pxc --emit-pxe` 同一 hello.px（两端各发一个 .pxe） | 两个 .pxe **sha256 相同**（`e205bd22…`，375 B）—— 与架构无关 |
| `pxvm` 跨跑：x86 pxvm 跑 arm 发的 .pxe / arm pxvm（qemu）跑 x86 发的 .pxe | 输出**逐字节一致**（`hello m533 aarch64` / `42`）· rc 均 0 |
| `native_symbols()` | 见 §一（383 / 449，差 66 = quic/h3） |

未做（如实）：无 aarch64 **真机**（集群 5 台全是 x86_64；CI 的 `ubuntu-24.04-arm` 是原生 arm64 runner，
`native-arm64` job 已在那里跑自举 + M201 能力面门 ⇒ 原生侧证据在 CI，不在本机）。
