# 编译缓存有界回收（.buildcache / .rtcache）

- 立档：2026-12-25（M538 · 缺陷 866-2 收尾）
- 权威实现：`selfhost/px_cache_gc.sh`（部署件 `/usr/local/sbin/dy-px-cache-gc.sh`，逐字节同一件）

## 0 一句话

`.buildcache`（用户程序产物缓存）与 `.rtcache`（runtime `.o` 预编译缓存）**必须有上限**：
定时器每 6h 回收一次，按「超龄（>30d）→ 超上限（收到上限−裕度 300MB）」两类规则从最旧的键开始删，
**当前 sem 键 + `.rtcache/bin` + `.rtcache/.semmap` 永远不碰**，清完真跑一次 `px build` 证明命中。

## 1 上限口径（硬上限）

| 缓存 | 部署上限（本机） | 脚本默认 | 说明 |
|---|---|---|---|
| `.buildcache` | **12000 MB**（12G） | 6000 MB | 2026-11-26 用户令「缓存上限调整为 12G」⇒ 部署侧 unit `Environment=MAX_BUILD_MB=12000`（上限是环境属性，不是产品常量） |
| `.rtcache` | **5000 MB** | 5000 MB | unit `MAX_RT_MB=5000` |

- 目标 = 上限 − 裕度（`HEADROOM_MB=300`）—— 留给回收期间的并发增量（缺陷 1002：卡着上限收会让收工实测超 0.15% 就 rc=4 叫人）。
- `MAX_AGE_DAYS=30`（M538 加）：即使没超上限，mtime 早于 30 天的键也清。
- `YOUNG_MIN=120`：最近 2 小时动过的键一律不碰（正在编译）。
- 本机 `.rtcache` 实测 ~4.7G 贴着 5G 上限 ⇒ 超龄淘汰是它的主要回收路径。

## 2 保护项（删了会冷编译）

- `.rtcache/<当前 sem 键>`：没有显式 `PX_KEEP_KEY` 时，脚本自己调 `tools/px rtkey` 取当前 rtkey（M538 加；
  原来只有环境变量口、服务单元没给 ⇒ 等于没保护）
- `.rtcache/bin`（`pxnorm` 小工具）· `.rtcache/.semmap`（raw→sem 映射）
- 判据：这三件若回收前在场，回收后必须仍在（`P1-FAIL` 即 rc=1）

## 3 机械段与驱动力

- 单元：`dy-px-cache-gc.service`（oneshot）· `dy-px-cache-gc.timer`（`OnUnitActiveSec=6h` · Persistent）
- 失败（rc≠0）⇒ `ExecStopPost` 走 `dy-notify.sh p1 px-cache-gc`（不自建通道）
- `ExecStart=... --smoke`（M538 加）：清完真跑一次 `px build` 小探针，耗时 ≤ `SMOKE_MAX_MS`（默认 8000ms）
  才算过 —— 热命中 0.3–1.6s，冷编译 30s+；超时 ⇒ rc=5（记 `SMOKE-FAIL`）
- 日志：`/var/log/dy-px-cache-gc.log`（每轮 `before/after` + `smoke: build_ms=… hit=…`）
- 门：`m446_cache_bounded`（`selfhost/check_cache_bounded.sh`）—— 脚本在场 + `--self-test` 全绿 +
  部署副本逐字节一致 + unit 有 `PX_REPO`/`--smoke` + timer enabled

## 4 「缓存利用率」怎么看（du 判据）

**看 `px build` 命中时间，不看目录大小。**
- 热命中：`PX_BUILD_VERBOSE=1 px build x.px` 打印 `缓存命中 key=…`，~0.3s（只静态链接）
- 冷编译：无 `缓存命中` 行，≥30s（runtime `.o` 全部现编）
- 目录大小只说明「存了多少」，不说明「存的是不是当前键」；`du` 看到 12G 不等于缓存有用，
  看到 4G 也不等于会冷编译。唯一判据是上面那条命中耗时。

## 5 改上限 / 部署

- 改上限：只改 unit 的 `Environment=`（`systemctl daemon-reload` + `systemctl show -p Environment` 复核），
  不改仓库脚本默认（默认值只给 CI/新机起手用）。
- 改脚本：改 `selfhost/px_cache_gc.sh` → `cp` 到 `/usr/local/sbin/dy-px-cache-gc.sh`（`m446_cache_bounded` C3 会比对）。
- 回滚：`/etc/systemd/system/dy-px-cache-gc.service.bak-20261225`（M538 改 `--smoke` 前）+ git revert 脚本改动。
- 别踩：分片工作树 wt1-8 里也各有一份 `.buildcache`/`.rtcache`；工作树是临时件，
  循环里用 `shard_run.sh` 自建自删，回收只看主树 `$PX_REPO`。

## 6 沿革

- 2026-11-24：一次性 GC 脚本（`/tmp/gc-cache-20261124.sh`，早被清）—— 不在链里、不会自动再跑
- 2026-11-25（M446 · 866-2）：`selfhost/px_cache_gc.sh` + timer（6h）+ 门 `m446_cache_bounded`
- 2026-11-26：用户令上限 12G（部署侧覆盖）
- 2026-12-25（M538）：补「自动保护当前 sem 键」·「超龄 30d 淘汰」·「清完 `--smoke` 实测命中」+ 本文档
