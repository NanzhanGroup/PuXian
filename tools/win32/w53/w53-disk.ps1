# ============================================================
# W53 disk-side verdict (independent of what .px believes)
# ------------------------------------------------------------
# .NET reads the *stored* names, the alternate data streams and the file
# attributes directly -- a .px process listing its own view is self-consistent
# by construction (W35 lesson), so the verdict must come from here.
#
# Usage: powershell -ExecutionPolicy Bypass -File w53-disk.ps1 -Work <dir> -Log <logfile> [-Arm <name>]
# Prints PASS/FAIL lines, last line: W53DISK ok=N fail=M
# ============================================================
param(
  [Parameter(Mandatory=$true)][string]$Work,
  [Parameter(Mandatory=$true)][string]$Log,
  [string]$Arm = "new"
)

$ok = 0; $fail = 0
function Rep([string]$name, [bool]$cond, [string]$detail) {
  if ($cond) { Write-Output ("PASS {0} {1}" -f $name, $detail); $script:ok++ }
  else       { Write-Output ("FAIL {0} {1}" -f $name, $detail); $script:fail++ }
}

Write-Output ("# arm={0} work={1}" -f $Arm, $Work)

# ---- D1 real bytes of a.txt (independent of the .px read) ----
$p = Join-Path $Work 'a.txt'
if (Test-Path -LiteralPath $p) {
  $bytes = [System.IO.File]::ReadAllBytes($p)
  $txt = [System.Text.Encoding]::UTF8.GetString($bytes)
  Rep 'D1_a_txt_intact' ($txt -eq 'ORIG') ("len=" + $bytes.Length + " content=[" + $txt + "]")
} else {
  Rep 'D1_a_txt_intact' $false 'a.txt missing'
}

# ---- D2 no name that differs from its trimmed form (silently normalized) ----
$bad = @()
Get-ChildItem -LiteralPath $Work -Force | ForEach-Object {
  $n = $_.Name
  if ($n -ne $n.TrimEnd(' ', '.')) { $bad += $n }
}
Rep 'D2_no_normalized_names' ($bad.Count -eq 0) ("bad=" + ($bad -join '|'))

# ---- D3 no alternate data stream anywhere in the work tree ----
$ads = @()
Get-ChildItem -LiteralPath $Work -Force -File -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
  $f = $_.FullName
  try {
    Get-Item -LiteralPath $f -Stream * -ErrorAction Stop | ForEach-Object {
      if ($_.Stream -ne ':$DATA' -and $_.Stream -ne '') { $ads += ($f + ' :' + $_.Stream) }
    }
  } catch { }
}
Rep 'D3_no_ads_created' ($ads.Count -eq 0) ("streams=" + ($ads -join '|'))

# ---- D4 readonly leftovers must be gone ----
$roFile = Test-Path -LiteralPath (Join-Path $Work 'ro.txt')
$roDir  = Test-Path -LiteralPath (Join-Path $Work 'ro_dir')
Rep 'D4_readonly_file_removed' (-not $roFile) ("ro.txt exists=" + $roFile)
Rep 'D4_readonly_dir_removed'  (-not $roDir)  ("ro_dir exists=" + $roDir)

# ---- D5 no dir created from a dotted/spaced name ----
$dp = Test-Path -LiteralPath (Join-Path $Work 'd_pt')
$dsp = Test-Path -LiteralPath (Join-Path $Work 'd_sp')
Rep 'D5_trailing_dot_dir_absent'   (-not $dp)  ("d_pt exists=" + $dp)
Rep 'D5_trailing_space_dir_absent' (-not $dsp) ("d_sp exists=" + $dsp)

# ---- D6 non-ASCII name stored with the exact expected code points ----
$want = [string][char]0x4E2D + [string][char]0x6587 + '.txt'
$hits = Get-ChildItem -LiteralPath $Work -Force | Where-Object { $_.Name -eq $want }
if ($hits.Count -eq 1) {
  $cp = ($hits[0].Name.ToCharArray() | ForEach-Object { 'U+{0:X4}' -f [int]$_ }) -join ' '
  Rep 'D6_nonascii_name_exact' $true ("name=" + $hits[0].Name + " cps=" + $cp)
} else {
  Rep 'D6_nonascii_name_exact' $false ("hits=" + $hits.Count)
}

# ---- D7 log is valid UTF-8 (the shim's gate messages are Chinese, on purpose) ----
if (Test-Path -LiteralPath $Log) {
  $raw = [System.IO.File]::ReadAllBytes($Log)
  $nonAscii = ($raw | Where-Object { $_ -gt 0x7F }).Count
  $strict = New-Object System.Text.UTF8Encoding($false, $true)
  $isUtf8 = $true
  try { [void]$strict.GetString($raw) } catch { $isUtf8 = $false }
  Rep 'D7_log_valid_utf8' $isUtf8 ("bytes=" + $raw.Length + " non_ascii=" + $nonAscii)
} else {
  Rep 'D7_log_valid_utf8' $false 'log missing'
}

# ---- D8 whatever the arm, the tree contains no leftovers that .px could not see ----
$names = (Get-ChildItem -LiteralPath $Work -Force | ForEach-Object { $_.Name }) -join ','
Write-Output ("OBS tree=" + $names)

Write-Output ("W53DISK ok={0} fail={1}" -f $ok, $fail)
