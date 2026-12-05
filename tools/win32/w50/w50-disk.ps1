# ============================================================
# W50 · 磁盘侧判决器
# ------------------------------------------------------------
# 为什么要单独一份：.px 自己 list_dir / exists 自己看，永远自洽 ——
# Windows 会把尾随点/空格剥掉、把 ':' 后面变成数据流，被剥被藏的那一侧
# 从语言内部看是"一切正常"。只有 .NET 直读原始名 + 列数据流才看得见真相。
#
# 用法： pwsh -NoProfile -File w50-disk.ps1 -Work D:\Temp\w50\work [-Deep <深层目录>]
# ============================================================
param([string]$Work = "D:\Temp\w50\work", [string]$Deep = "")
$ErrorActionPreference = "Continue"

function RawNames($dir){
  if(-not (Test-Path -LiteralPath $dir)){ Write-Output "  [dir missing] $dir"; return }
  [System.IO.DirectoryInfo]::new($dir).GetFileSystemInfos() | ForEach-Object {
    $n = $_.Name
    $isDir = ($_.GetType().Name -eq "DirectoryInfo")
    $flag = ""
    if($n -match " $"){ $flag += " <TRAILING-SPACE>" }
    if($n -match "\.$"){ $flag += " <TRAILING-DOT>" }
    $kind = "file"
    if($isDir){ $kind = "dir " }
    Write-Output ("  [{0}] len={1,3} '{2}'{3}" -f $kind, $n.Length, $n, $flag)
  }
}

Write-Output "=== DISK SIDE ===  $Work"

Write-Output "-- raw names (.NET direct, no Win32 normalization) --"
RawNames $Work

Write-Output "-- T1: actual content of a.txt --"
$a = Join-Path $Work "a.txt"
if(Test-Path -LiteralPath $a){ Write-Output ("  content=[" + (Get-Content -LiteralPath $a -Raw) + "]") } else { Write-Output "  [no a.txt]" }

Write-Output "-- T3: adsbase base file + streams --"
$ads = Join-Path $Work "adsbase"
if(Test-Path -LiteralPath $ads){
  $fi = Get-Item -LiteralPath $ads
  Write-Output ("  base length=" + $fi.Length + " attr=" + $fi.Attributes)
  Get-Item -LiteralPath $ads -Stream * | ForEach-Object { Write-Output ("  stream '" + $_.Stream + "' bytes=" + $_.Length) }
} else { Write-Output "  [no adsbase]" }

Write-Output "-- T4: ro.txt attributes --"
$ro = Join-Path $Work "ro.txt"
if(Test-Path -LiteralPath $ro){ Write-Output ("  present, attr=" + (Get-Item -LiteralPath $ro).Attributes) } else { Write-Output "  gone (deleted)" }

Write-Output "-- T7: deep dot dir raw names --"
if($Deep -ne ""){ RawNames $Deep } else { Write-Output "  (Deep not given)" }

Write-Output "DISK-REPORT END"
