# ============================================================
#  w43_bootstrap.ps1 -- 在真机上把分块补丁拼回来并装好（W43）
# ------------------------------------------------------------
#  为什么需要它：真机通道在 2026-12-01 21:1x 表现出「持续吞吐塌陷」：
#    14.7 MB 整包推送三次失败（设备不在线 / 写连接 i/o timeout）
#     2.0 MB         两次失败（下行写等待超时 13s）
#     293 KB 单块    成功
#  ⇒ 结论：单次推送的可持续字节数 ≈ 数百 KB。办法是分块推 + 设备侧拼接。
#  这个脚本只做「拼接 + 解压 + 校验」，一条 exec 就能跑完，减少往返次数。
#
#  用法（云端下发）：
#    powershell -NoProfile -ExecutionPolicy Bypass -File D:\tmp\w43_bootstrap.ps1
#  参数（都有默认值）：
#    -Parts  分块所在目录（默认 D:\GreenApp\ws-win\files\inbox）
#    -Dest   解压目标（默认 D:\tmp\w43）
#    -Base   已存在的整包（默认 0.3.13 zip，作为基线；补丁会覆盖 bin\pxi.exe）
#    -PxiSha 期望的 pxi.exe sha256（默认 W43 那份）
# ============================================================
param(
    [string]$Parts = 'D:\GreenApp\ws-win\files\inbox',
    [string]$Dest  = 'D:\tmp\w43',
    [string]$Base  = 'D:\GreenApp\ws-win\files\inbox\PuXianWin-0.3.13-x86_64.zip',
    [string]$PxiSha = 'fcd4879edc9e17a84d534f7092b86a27fe304eda0261e7694726ac2cf85baf80'
)
$ErrorActionPreference = 'Stop'

$zip = Join-Path $Dest 'w43-patch.zip'
New-Item -ItemType Directory -Path $Dest -Force | Out-Null

# ---- 1. 拼接分块（w43p.00 .. w43p.06，顺序按文件名）----
$parts = Get-ChildItem -Path $Parts -Filter 'w43p.*' | Sort-Object Name
if ($parts.Count -eq 0) { throw "没找到分块 w43p.*（$Parts）" }
$fs = [IO.File]::Open($zip, 'Create', 'Write')
try {
    foreach ($p in $parts) {
        $b = [IO.File]::ReadAllBytes($p.FullName)
        $fs.Write($b, 0, $b.Length)
    }
} finally { $fs.Close() }
"parts=$($parts.Count) zip=$((Get-Item $zip).Length)"

# ---- 2. 基线包（若尚未解压）----
$root = Join-Path $Dest 'PuXianWin-0.3.13-x86_64'
if (-not (Test-Path $root)) {
    Expand-Archive -Path $Base -DestinationPath $Dest -Force
    "base expanded: $Base"
} else { "base already there" }

# ---- 3. 补丁覆盖（bin\pxi.exe + storm.cmd）----
$tmp = Join-Path $Dest '_patch'
if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
Expand-Archive -Path $zip -DestinationPath $tmp -Force
Copy-Item (Join-Path $tmp 'pxi.exe')    (Join-Path $root 'bin\pxi.exe')  -Force
Copy-Item (Join-Path $tmp 'storm.cmd')  (Join-Path $root 'storm.cmd')    -Force

# ---- 4. 校验 ----
$got = (Get-FileHash (Join-Path $root 'bin\pxi.exe') -Algorithm SHA256).Hash.ToLower()
"pxi_sha=$got"
if ($got -ne $PxiSha) { throw "pxi.exe 校验失败：期望 $PxiSha" }
"OK root=$root"
