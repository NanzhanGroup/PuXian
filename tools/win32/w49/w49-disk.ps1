# W49 disk-side check -- ASCII only on purpose (codepage 936 safe)
# Goal: verify what is REALLY on disk, not what the .px thinks it wrote.
#   - real file names + UTF-16 code points (so mojibake is visible as numbers)
#   - attributes (ReadOnly must be gone/gone-file after remove)
#   - log bytes decoded BOTH as UTF-8 and as GBK(936)
param(
  [string]$Dir = 'D:\Temp\w49\work\ip',
  [string]$Log = ''
)
$ErrorActionPreference = 'Continue'
Write-Output ('=== DISK SIDE dir=' + $Dir + ' ===')
if (-not (Test-Path -LiteralPath $Dir)) {
  Write-Output 'DIR MISSING'
} else {
  $items = Get-ChildItem -LiteralPath $Dir -Force | Sort-Object Name
  Write-Output ('entry_count=' + $items.Count)
  foreach ($it in $items) {
    $n = $it.Name
    $cp = ($n.ToCharArray() | ForEach-Object { [int]$_ }) -join ','
    $kind = 'file'
    if ($it.PSIsContainer) { $kind = 'dir ' }
    Write-Output ('NAME kind=' + $kind + ' len=' + $n.Length + ' attr=' + $it.Attributes + ' cp=' + $cp)
  }
}
Write-Output '=== GHOST DOT/SPACE NAME SCAN ==='
$hits = @()
try {
  $hits = Get-ChildItem -LiteralPath $Dir -Recurse -Force -ErrorAction SilentlyContinue |
          Where-Object { $_.Name -match '[. ]$' }
} catch { Write-Output ('scan error: ' + $_.Exception.Message) }
if ($hits -and $hits.Count -gt 0) {
  foreach ($h in $hits) {
    Write-Output ('GHOST name_len=' + $h.Name.Length + ' attr=' + $h.Attributes + ' path_len=' + $h.FullName.Length)
  }
} else {
  Write-Output 'GHOST none'
}
if ($Log -ne '' -and (Test-Path -LiteralPath $Log)) {
  Write-Output '=== LOG DUAL DECODE ==='
  $bytes = [System.IO.File]::ReadAllBytes($Log)
  Write-Output ('LOG bytes=' + $bytes.Length)
  $u8 = [System.Text.Encoding]::UTF8.GetString($bytes)
  $gb = [System.Text.Encoding]::GetEncoding(936).GetString($bytes)
  $u8line = ($u8 -split "`n" | Where-Object { $_ -match 'console_cn' } | Select-Object -First 1)
  $gbline = ($gb -split "`n" | Where-Object { $_ -match 'console_cn' } | Select-Object -First 1)
  Write-Output ('AS_UTF8 line_present=' + [bool]$u8line)
  if ($u8line) {
    $cp8 = ($u8line.TrimEnd().ToCharArray() | ForEach-Object { [int]$_ }) -join ','
    Write-Output ('AS_UTF8 cp=' + $cp8)
  }
  Write-Output ('AS_GBK  line_present=' + [bool]$gbline)
  if ($gbline) {
    $cpb = ($gbline.TrimEnd().ToCharArray() | ForEach-Object { [int]$_ }) -join ','
    Write-Output ('AS_GBK  cp=' + $cpb)
  }
}
Write-Output '=== DISK SIDE END ==='
