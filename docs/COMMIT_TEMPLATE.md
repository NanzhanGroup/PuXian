# 提交消息模板（PuXian）

每条提交消息按下面的形写。**机器可读的一段是 `SCOPE:`** —— 它让
`selfhost/commit_scope.py`（M524 · 缺陷 1104）不用猜自然语言措辞就能核对
「这个提交改的文件是不是它声称做的事」。

```
M<里程碑> <一句话主题>

- 改了什么（要点 1）
- 改了什么（要点 2）

SCOPE: runtime/runtime.c selfhost/interp.px examples/m524_xxx/verify.sh
```

## SCOPE: 段的口径

- 一行，逗号或空格分隔的**仓库相对路径**（或文件名，匹配 basename 即可）。
- 列本提交**主题以外**改到的文件；主题内的夹具/文档/基线表（CHANGELOG、
  gate_time_baseline.tsv、gates.registry.sh、ci.yml、golden/*、docs/**）不必列。
- 不写 `SCOPE:` 也算合法提交 —— 此时 `commit_scope.py` 只能在消息正文与
  CHANGELOG 新增行里找文件名（那正是 D1104 的误报来源）。

## 工具怎么用（warn 档，不判红）

```
python3 selfhost/commit_scope.py --range HEAD~20..HEAD   # 扫最近 20 个提交
python3 selfhost/commit_scope.py --self-test             # 夹具自测 6 例
bash selfhost/check_commit_scope.sh                      # 门（= 自测 + 真仓 warn 档扫描 + 台账）
```

台账：`/data/autodrive/commit-scope-ledger.tsv`（每次门跑追加一行）。
**口径：攒 3 个里程碑（≈60 提交）后复算误报率，<5% 才考虑转红**（见
`20261207-D1104-COMMIT-SCOPE/PROPOSAL.md` §4）。
