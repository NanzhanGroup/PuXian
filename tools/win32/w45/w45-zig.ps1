# w45-zig.ps1 -- zig 0.16.0 for the W45 real-box battery (hongfuyuan / 192.168.1.52)
# ASCII only on purpose: cmd.exe / PowerShell on an ACP=936 box must not depend
# on the file encoding.
#
# Order of preference
#   0. zig.exe already unpacked under D:\GreenApp  -> reuse, just fix PATH
#   1. a zip already sitting on this box (D:\Temp\zig-win-x86_64-0.16.0.zip)
#      -> size + sha256 verified, then unpacked.  NO download at all.
#   2. last resort: download (ziglang.org is ~16 KB/s from some boxes, so the
#      speed guard aborts and tries the mirror)
#   3. put the folder on the SYSTEM PATH (self-elevates once through UAC)
#
# Only writes under -Root and the machine PATH.  Never deletes a user zip.

param(
  [string]$Root     = 'D:\GreenApp',
  [string]$Version  = '0.16.0',
  [string]$LocalZip = 'D:\Temp\zig-win-x86_64-0.16.0.zip',
  [int]$MaxSeconds  = 900,
  [int]$MinKBps     = 40,
  [switch]$NoPath
)

$ErrorActionPreference = 'Continue'
$SHA  = '68659eb5f1e4eb1437a722f1dd889c5a322c9954607f5edcf337bc3684a75a7e'
$SIZE = 97217739

function T($m) { Write-Host ("[{0:HH:mm:ss}] {1}" -f (Get-Date), $m) }

function Set-MachinePath([string]$dir) {
  if ($NoPath) { T '[PATH] skipped by -NoPath'; return }
  $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
  if ($null -eq $machine) { $machine = '' }
  $parts = $machine -split ';' | Where-Object { $_ -ne '' }
  if ($parts -contains $dir) { T '[PATH] already in SYSTEM PATH, nothing to do'; return }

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
    T '[PATH] appended to SYSTEM PATH (already elevated)'
  } catch {
    T '[PATH] needs admin, asking UAC once ...'
    try {
      Start-Process -FilePath 'powershell.exe' -Verb RunAs -Wait -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $inner
      ) | Out-Null
      $chk = [Environment]::GetEnvironmentVariable('Path', 'Machine')
      if (($chk -split ';') -contains $dir) { T '[PATH] appended to SYSTEM PATH by elevated process' }
      else { T '[PATH] elevated write did not take effect -- run zig-setup.cmd manually' }
    } catch {
      T ('[PATH] declined or failed: ' + $_.Exception.Message)
      T '[PATH] run zig-setup.cmd later if you want it machine-wide'
    }
  }
}

function Verify-Zip([string]$p) {
  try { $n = (Get-Item -LiteralPath $p).Length } catch { T "  cannot stat: $p"; return $false }
  T ("  size  : $n (want $SIZE)")
  if ($n -ne $SIZE) { T '  REJECT: size mismatch'; return $false }
  $h = (Get-FileHash -Algorithm SHA256 -LiteralPath $p).Hash.ToLower()
  T ("  sha256: $h")
  if ($h -ne $SHA) { T '  REJECT: sha256 mismatch'; return $false }
  T '  ACCEPT: size and sha256 match the official 0.16.0 build'
  return $true
}

function Unpack([string]$zip, [string]$dest) {
  if (-not (Test-Path $dest)) { New-Item -ItemType Directory -Path $dest -Force | Out-Null }
  $tar = Get-Command tar.exe -ErrorAction SilentlyContinue
  $sw = [Diagnostics.Stopwatch]::StartNew()
  if ($tar) {
    T ("  unpack: tar.exe -xf (fast path, 20k+ files)")
    & $tar.Source -xf $zip -C $dest 2>&1 | ForEach-Object { Write-Host ("    tar: " + $_) }
    $rc = $LASTEXITCODE
    $sw.Stop()
    T ("  tar rc=$rc in {0:N1}s" -f $sw.Elapsed.TotalSeconds)
    if ($rc -eq 0) { return $true }
    T '  tar failed, falling back to Expand-Archive'
  }
  T '  unpack: Expand-Archive (slow path)'
  try { Expand-Archive -LiteralPath $zip -DestinationPath $dest -Force -ErrorAction Stop }
  catch { T ('  expand failed: ' + $_.Exception.Message); return $false }
  $sw.Stop()
  T ("  expanded in {0:N1}s" -f $sw.Elapsed.TotalSeconds)
  return $true
}

# ---------------------------------------------------------------- 0. already there
$dir = Join-Path $Root ("zig-x86_64-windows-" + $Version)
$exe = Join-Path $dir 'zig.exe'
if (Test-Path $exe) {
  T "already unpacked: $exe"
  T ("zig version: " + (& $exe version 2>&1))
  Set-MachinePath $dir
  T "ZIG_READY dir=$dir"
  exit 0
}

# ---------------------------------------------------------------- 1. local zip on disk
$cands = New-Object System.Collections.Generic.List[string]
if ($LocalZip) { $cands.Add($LocalZip) }
foreach ($c in @(
  'D:\Temp\zig-win-x86_64-0.16.0.zip',
  'D:\Temp\zig-x86_64-windows-0.16.0.zip',
  (Join-Path $Root 'zig-win-x86_64-0.16.0.zip'),
  (Join-Path $Root 'zig-x86_64-windows-0.16.0.zip')
)) { if ($c -and -not ($cands -contains $c)) { $cands.Add($c) } }

$zip = $null
foreach ($c in $cands) {
  if ($c -and (Test-Path -LiteralPath $c)) {
    T ("[local] candidate: $c")
    if (Verify-Zip $c) { $zip = $c; break }
  }
}
$fromLocal = ($null -ne $zip)

# ---------------------------------------------------------------- 2. download
if (-not $zip) {
  T '[net] no verified local zip, downloading'
  $urls = @(
    'https://ziglang.org/download/0.16.0/zig-x86_64-windows-0.16.0.zip',
    'https://pkg.macheng.net.cn/zig/0.16.0/zig-x86_64-windows-0.16.0.zip'
  )
  if (-not (Test-Path $Root)) { New-Item -ItemType Directory -Path $Root -Force | Out-Null }
  $dl = Join-Path $Root ('zig-' + $Version + '-x86_64-windows.zip')
  $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
  if ($curl) { T ('curl: ' + $curl.Source) } else { T 'curl.exe not found, falling back to WebClient' }
  foreach ($u in $urls) {
    T ('download: ' + $u)
    if (Test-Path $dl) { Remove-Item $dl -Force -ErrorAction SilentlyContinue }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    if ($curl) {
      $cargs = @('-L', '--fail', '--retry', '2', '--max-time', "$MaxSeconds",
                 '--speed-limit', "$($MinKBps * 1024)", '--speed-time', '60',
                 '-o', $dl, $u)
      & $curl.Source @cargs 2>&1 | ForEach-Object { Write-Host ('  curl: ' + $_) }
    } else {
      try {
        $wc = New-Object System.Net.WebClient
        $wc.Headers.Add('User-Agent', 'w45-verify')
        $wc.DownloadFile($u, $dl)
      } catch { Write-Host ('  webclient: ' + $_.Exception.Message) }
    }
    $sw.Stop()
    if (-not (Test-Path $dl)) { T '  no file landed'; continue }
    $n = (Get-Item $dl).Length
    $mbps = 0
    if ($sw.Elapsed.TotalSeconds -gt 0) { $mbps = [math]::Round($n / 1MB / $sw.Elapsed.TotalSeconds, 2) }
    T ('  got {0} bytes in {1:N1}s = {2} MB/s' -f $n, $sw.Elapsed.TotalSeconds, $mbps)
    if (Verify-Zip $dl) { $zip = $dl; break }
  }
}

if (-not $zip) { T 'ZIG_FAILED no verified zig zip (not on disk, download unusable)'; exit 1 }

# ---------------------------------------------------------------- 3. unpack
T ('unpacking {0} -> {1}' -f $zip, $Root)
if (-not (Unpack $zip $Root)) { T 'ZIG_FAILED unpack error'; exit 1 }

if (-not (Test-Path $exe)) {
  $hit = Get-ChildItem $Root -Recurse -Filter 'zig.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($hit) { T ('found zig.exe at ' + $hit.FullName); $dir = Split-Path $hit.FullName -Parent; $exe = $hit.FullName }
}
if (-not (Test-Path $exe)) { T 'ZIG_FAILED zig.exe missing after unpack'; exit 1 }

$v = & $exe version 2>&1
T ('zig version: ' + $v)
T ('zig dir    : ' + $dir)

# a zip we downloaded ourselves is a temp artifact and may go; a user zip stays
if (-not $fromLocal) { Remove-Item $zip -Force -ErrorAction SilentlyContinue }

Set-MachinePath $dir
T "ZIG_READY dir=$dir ver=$v"
exit 0
