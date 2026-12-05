# ============================================================
# W53 helper: build the >260-char directory tree used by W53 R7
# (a .px process cannot create a 284-char tree one level at a time without
#  a loop, and the point of R7 is the *write*, not the tree building)
# Prints nothing important; writes the deepest path into <Work>\_deep.txt
# ============================================================
param([Parameter(Mandatory=$true)][string]$Work)

$deep = Join-Path $Work 'lpdeep'
if (-not (Test-Path -LiteralPath $deep)) { New-Item -ItemType Directory -Path $deep -Force | Out-Null }
if ((Get-ChildItem -LiteralPath $deep -Directory -ErrorAction SilentlyContinue).Count -eq 0) {
  $p = $deep
  1..12 | ForEach-Object { $p = $p + '\0123456789abcdefghij'; New-Item -ItemType Directory -Path $p -Force | Out-Null }
}
$leaf = (Get-ChildItem -LiteralPath $deep -Directory -Recurse | Sort-Object { $_.FullName.Length } -Descending | Select-Object -First 1).FullName
Set-Content -LiteralPath (Join-Path $Work '_deep.txt') -Value $leaf -Encoding ascii
Write-Output ("deep_len=" + $leaf.Length)
