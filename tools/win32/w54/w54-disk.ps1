# ============================================================
# w54-disk.ps1 -- disk-side verdict for the W54 NEW arm
# ------------------------------------------------------------
# Why out-of-process: a .px process that lists its own directory and reads its
# own files is self-consistent by construction. W35/W49/W50 all burned on that.
# So the bytes and the ATTRIBUTES are read with .NET here, after w54-rename.px
# has finished and deliberately left its artifacts behind.
#
# Judgements (all must hold):
#   D1  dst_ro.txt exists and reads back "AGAIN"
#       (A1 replaced OLD->NEW, B1 then overwrote with AGAIN; if the rename had
#        silently failed we would still see "OLD")
#   D2  dst_ro.txt is NOT ReadOnly any more
#       (the entry now points at what used to be src.txt, mode 0644; a stale
#        bit left behind would make every later write fail)
#   D3  src.txt is gone (the entry was consumed, not copied)
#   D4  no file or directory in the work dir has a name ending in ' ' or '.'
#       (renaming must not have produced a ghost entry)
#
# Usage: w54-disk.ps1 -Work <dir>
# Exit: 0 all pass / 1 any failure
# ============================================================
param([string]$Work = "$env:TEMP\w54")

$ok = 0; $fail = 0
function Report($name, $cond, $detail) {
    if ($cond) { Write-Output "PASS $name $detail"; $script:ok++ }
    else       { Write-Output "FAIL $name $detail"; $script:fail++ }
}

$dst = Join-Path $Work 'dst_ro.txt'
$src = Join-Path $Work 'src.txt'

# ---- D1 content ----
$content = $null
if (Test-Path $dst) { $content = [IO.File]::ReadAllText($dst) }
Report 'D1_content_replaced' ($content -eq 'AGAIN') ("content=[" + $content + "]")

# ---- D2 attributes ----
$ro = $null
if (Test-Path $dst) {
    $attr = [IO.File]::GetAttributes($dst)
    $ro = (($attr -band [IO.FileAttributes]::ReadOnly) -ne 0)
}
Report 'D2_no_stale_readonly_bit' ($ro -eq $false) ("readonly=" + $ro)

# ---- D3 source consumed ----
Report 'D3_src_consumed' ((Test-Path $src) -eq $false) ("src_exists=" + (Test-Path $src))

# ---- D4 no ghost names ----
$ghosts = @()
Get-ChildItem -LiteralPath $Work -Force | ForEach-Object {
    if ($_.Name -match '[ .]$') { $ghosts += $_.Name }
}
Report 'D4_no_ghost_names' ($ghosts.Count -eq 0) ("ghosts=[" + ($ghosts -join ',') + "]")

Write-Output ("W54-DISK ok=$ok fail=$fail")
if ($fail -gt 0) { exit 1 } else { exit 0 }
