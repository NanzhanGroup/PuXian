# w45-zig.ps1 -- fetch zig 0.16.0 (x86_64-windows), verify sha256, unpack,
#                then put it on the SYSTEM PATH (self-elevates once for that).
# ASCII only. Writes only under -Root and the machine PATH.
param(
  [string]$Root = 'D:\GreenApp',
  [string]$Version = '0.16.0',
  [int]$MaxSeconds = 900,
  [int]$MinKBps = 40,
  [switch]$NoPath
)
$ErrorActionPreference = 'Continue'
function T($m) { Write-Host ("[{0:HH:mm:ss}] {1}" -f (Get-Date), $m) }

function Set-MachinePath([string]$dir) {
  if ($NoPath) { T "[PATH] skipped by -NoPath"; return }
  $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
  if ($null -eq $machine) { $machine = '' }
  $parts = $machine -split ';' | Where-Object { $_ -ne '' }
  if ($parts -contains $dir) { T "[PATH] already in SYSTEM PATH, nothing to do"; return }

  $tmpl = @'
$m = [Environment]::GetEnvironmentVariable('Path','Machine')
if ($null -eq $m) { $m = '' }
if (-not (($m -split ';') -contains 'ZZZDIRZZZ')) {
  $new = ((($m -split ';') | Where-Object { $_ -ne '' }) + 'ZZZDIRZZZ') -join ';'
  [Environment]::SetEnvironmentVariable('Path', $new, 'Machine')
  Write-Host '[PATH] appended by elevated process'
} else {
  Write-Host '[PATH] already present'
}
'@
  $inner = $tmpl.Replace('ZZZDIRZZZ', $dir)
  try {
    $new = ($parts + $dir) -join ';'
    [Environment]::SetEnvironmentVariable('Path', $new, 'Machine')
    T "[PATH] appended to SYSTEM PATH"
  } catch {
    T "[PATH] needs admin, asking UAC once ..."
    try {
      Start-Process -FilePath 'powershell.exe' -Verb RunAs -Wait -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $inner
      ) | Out-Null
      $chk = [Environment]::GetEnvironmentVariable('Path', 'Machine')
      if (($chk -split ';') -contains $dir) { T "[PATH] appended to SYSTEM PATH by elevated process" }
      else { T "[PATH] elevated write did not take effect, run zig-setup.cmd manually" }
    } catch {
      T ("[PATH] declined or failed: " + $_.Exception.Message)
      T "[PATH] run zig-setup.cmd later if you want it machine-wide"
    }
  }
}

$dir = Join-Path $Root ("zig-x86_64-windows-" + $Version)
$exe = Join-Path $dir 'zig.exe'
if (Test-Path $exe) {
  T "already present: $exe"
  & $exe version
  Set-MachinePath $dir
  exit 0
}

# --- reuse any zig-* folder that already holds zig.exe (junction it into place)
if (Test-Path $Root) {
  Get-ChildItem $Root -Directory -Filter 'zig-*' -ErrorAction SilentlyContinue | ForEach-Object {
    $cand = Join-Path $_.FullName 'zig.exe'
    if ((Test-Path $cand) -and -not (Test-Path $exe)) {
      T ("reuse existing: " + $_.FullName)
      try { New-Item -ItemType Junction -Path $dir -Target $_.FullName -ErrorAction Stop | Out-Null } catch { }
    }
  }
  if (Test-Path $exe) { T "linked: $dir"; & $exe version; Set-MachinePath $dir; exit 0 }
}

$sha  = '68659eb5f1e4eb1437a722f1dd889c5a322c9954607f5edcf337bc3684a75a7e'
$size = 97217739
$urls = @(
  'https://ziglang.org/download/0.16.0/zig-x86_64-windows-0.16.0.zip',
  'https://pkg.macheng.net.cn/zig/0.16.0/zig-x86_64-windows-0.16.0.zip'
)
if (-not (Test-Path $Root)) { New-Item -ItemType Directory -Path $Root -Force | Out-Null }
$zip  = Join-Path $Root ("zig-" + $Version + "-x86_64-windows.zip")
$curl = Get-Command curl.exe -ErrorAction SilentlyContinue
if ($curl) { T ("curl: " + $curl.Source) } else { T "curl.exe not found, falling back to WebClient" }

$ok = $false
foreach ($u in $urls) {
  T ("download: " + $u)
  if (Test-Path $zip) { Remove-Item $zip -Force -ErrorAction SilentlyContinue }
  $sw = [Diagnostics.Stopwatch]::StartNew()
  if ($curl) {
    $cargs = @('-L', '--fail', '--retry', '2', '--max-time', "$MaxSeconds",
               '--speed-limit', "$($MinKBps * 1024)", '--speed-time', '60',
               '-o', $zip, $u)
    & $curl.Source @cargs 2>&1 | ForEach-Object { Write-Host ("  curl: " + $_) }
  } else {
    try {
      $wc = New-Object System.Net.WebClient
      $wc.Headers.Add('User-Agent', 'w45-verify')
      $wc.DownloadFile($u, $zip)
    } catch { Write-Host ("  webclient: " + $_.Exception.Message) }
  }
  $sw.Stop()
  if (-not (Test-Path $zip)) { T "  no file landed"; continue }
  $n = (Get-Item $zip).Length
  $mbps = 0
  if ($sw.Elapsed.TotalSeconds -gt 0) { $mbps = [math]::Round($n / 1MB / $sw.Elapsed.TotalSeconds, 2) }
  T ("  got {0} bytes in {1:N1}s = {2} MB/s" -f $n, $sw.Elapsed.TotalSeconds, $mbps)
  if ($n -ne $size) { T ("  size mismatch, want $size"); continue }
  $h = (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToLower()
  T ("  sha256: " + $h)
  if ($h -ne $sha) { T "  sha256 mismatch, rejecting"; continue }
  $ok = $true
  break
}
if (-not $ok) { T "FAILED to fetch a verified zig zip"; exit 1 }

T "unpacking to $Root ..."
$sw2 = [Diagnostics.Stopwatch]::StartNew()
try { Expand-Archive -LiteralPath $zip -DestinationPath $Root -Force -ErrorAction Stop }
catch { T ("expand failed: " + $_.Exception.Message); exit 1 }
$sw2.Stop()
T ("unpacked in {0:N1}s" -f $sw2.Elapsed.TotalSeconds)

if (-not (Test-Path $exe)) {
  $hit = Get-ChildItem $Root -Recurse -Filter 'zig.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($hit) { T ("found zig.exe at " + $hit.FullName); $dir = Split-Path $hit.FullName -Parent; $exe = $hit.FullName }
}
if (-not (Test-Path $exe)) { T "zig.exe still missing after unpack"; exit 1 }
$v = & $exe version 2>&1
T ("zig version: " + $v)
T ("zig dir    : " + $dir)
Remove-Item $zip -Force -ErrorAction SilentlyContinue
Set-MachinePath $dir
exit 0
