<#
.SYNOPSIS
    Combined Disk & User Storage Analyzer.

.DESCRIPTION
    Merges Disk_Space_Analyzer.ps1 and User_Storage_Analyzer.ps1 into one
    tool that walks the target drive/path ONE TIME and derives every report
    from that single in-memory dataset:
      1. Drive space summary
      2. Top-level folder sizes under -RootPath
      3. Per-user total storage (under Users\)
      4. Largest sub-folders per user
      5. Largest individual files across all users
      6. Storage by file extension (across all users)
      7. Optional CSV export of every section

    WHY THIS IS MORE EFFICIENT:
    The two original scripts each called Get-ChildItem -Recurse repeatedly
    over overlapping paths - the Users folder alone was fully re-walked
    separately for: user totals, per-user sub-folders, large files, and the
    file-type breakdown (4 full recursive scans of the same tree, plus a 5th
    partial scan for top-level root folders). This version walks the tree
    exactly once and reuses the resulting file list for every report, which
    is dramatically faster on large drives.

    WHY THIS IS MORE ACCURATE:
    Get-ChildItem -Recurse and [IO.Directory]::EnumerateFiles() can both
    silently abort or truncate results the moment they hit one
    access-denied folder (e.g. a permission-protected user profile). This
    script uses a manual iterative walker that tries each folder
    independently, skips the ones it can't read, and reports how many (and
    which) folders were skipped - so you know the numbers are complete
    rather than silently under-counted. It also skips reparse
    points/junctions (e.g. AppData shortcuts, OneDrive links) to avoid
    double-counting the same files or looping forever.

.PARAMETER RootPath
    Root of the drive/path to scan (default: C:\)

.PARAMETER UsersFolderName
    Name of the user-profiles folder directly under RootPath (default: Users)

.PARAMETER TopFolders
    How many top-level folders to show (default: 20)

.PARAMETER TopUsers
    How many users to show in the ranking (default: 10)

.PARAMETER TopSubfolders
    How many sub-folders to show per user (default: 8)

.PARAMETER TopFiles
    How many largest individual files to show (default: 20)

.PARAMETER MinFileSizeMB
    Minimum file size (MB) to be considered a "large file" (default: 50)

.PARAMETER TopFileTypes
    How many file extensions to show in the type breakdown (default: 15)

.PARAMETER ExportPath
    Optional folder to export CSV reports into. Created if it doesn't exist.

.EXAMPLE
    .\Storage_Analyzer.ps1
.EXAMPLE
    .\Storage_Analyzer.ps1 -RootPath "D:\" -MinFileSizeMB 100 -ExportPath "C:\Temp\StorageReport"
#>

[CmdletBinding()]
param(
    [string]$RootPath        = "C:\",
    [string]$UsersFolderName = "Users",
    [int]$TopFolders         = 20,
    [int]$TopUsers           = 10,
    [int]$TopSubfolders      = 8,
    [int]$TopFiles           = 20,
    [int]$MinFileSizeMB      = 50,
    [int]$TopFileTypes       = 15,
    [string]$ExportPath
)

$ErrorActionPreference = "Stop"

# ── Helpers ──────────────────────────────────────────────────────────────────

function Format-Size {
    param([long]$Bytes)
    if     ($Bytes -ge 1GB) { "{0:N2} GB" -f ($Bytes / 1GB) }
    elseif ($Bytes -ge 1MB) { "{0:N1} MB" -f ($Bytes / 1MB) }
    elseif ($Bytes -ge 1KB) { "{0:N0} KB" -f ($Bytes / 1KB) }
    else                    { "$Bytes B" }
}

function Show-Bar {
    param([double]$Value, [double]$Max, [int]$Width = 30)
    if ($Max -le 0) { $Max = 1 }
    $filled = [math]::Max(1, [math]::Min([math]::Round(($Value / $Max) * $Width), $Width))
    return ("[" + ("█" * $filled) + ("░" * ($Width - $filled)) + "]")
}

# Single-pass, error-resilient recursive file walker.
# Skips reparse points/junctions (prevents double-counting & infinite loops)
# and continues past access-denied folders instead of aborting the scan.
function Get-AllFilesSafe {
    param([string]$Path)

    $files   = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
    $skipped = [System.Collections.Generic.List[string]]::new()
    $stack   = [System.Collections.Generic.Stack[System.IO.DirectoryInfo]]::new()
    $stack.Push([System.IO.DirectoryInfo]::new($Path))

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $dirCount = 0

    while ($stack.Count -gt 0) {
        $dir = $stack.Pop()
        $dirCount++

        if ($sw.ElapsedMilliseconds -gt 200) {
            Write-Progress -Activity "Scanning $Path" `
                -Status "$($files.Count) files in $dirCount folders" `
                -CurrentOperation $dir.FullName
            $sw.Restart()
        }

        try {
            foreach ($child in $dir.EnumerateFileSystemInfos()) {
                if ($child.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
                    continue
                }
                if ($child -is [System.IO.DirectoryInfo]) {
                    $stack.Push($child)
                }
                else {
                    $files.Add($child)
                }
            }
        }
        catch {
            $skipped.Add($dir.FullName)
        }
    }

    Write-Progress -Activity "Scanning $Path" -Completed
    [PSCustomObject]@{ Files = $files; Skipped = $skipped; FolderCount = $dirCount }
}

# ── Header ───────────────────────────────────────────────────────────────────

Clear-Host
Write-Host "`n╔══════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host   "║              STORAGE ANALYZER                             ║" -ForegroundColor Cyan
Write-Host   "╚══════════════════════════════════════════════════════════╝" -ForegroundColor Cyan

try {
    $RootPath = (Resolve-Path -LiteralPath $RootPath).ProviderPath.TrimEnd('\') + '\'
}
catch {
    Write-Host "`nCould not resolve path: $RootPath" -ForegroundColor Red
    return
}

# ── Drive Summary ────────────────────────────────────────────────────────────

$driveLetter = Split-Path -Qualifier $RootPath -ErrorAction SilentlyContinue
if ($driveLetter) {
    $disk = Get-PSDrive -Name $driveLetter.TrimEnd(':') -ErrorAction SilentlyContinue
    if ($disk) {
        $usedGB  = [math]::Round($disk.Used  / 1GB, 1)
        $freeGB  = [math]::Round($disk.Free  / 1GB, 1)
        $totalGB = [math]::Round(($disk.Used + $disk.Free) / 1GB, 1)
        $pctUsed = if ($totalGB -gt 0) { [math]::Round(($usedGB / $totalGB) * 100, 1) } else { 0 }

        Write-Host "`n Drive: $driveLetter   Total: $totalGB GB   Used: $usedGB GB   Free: $freeGB GB   ($pctUsed% used)" -ForegroundColor White
        Write-Host " $(Show-Bar $usedGB $totalGB 50)`n" -ForegroundColor Yellow
    }
}

# ── Single full-tree scan ───────────────────────────────────────────────────

Write-Host "Scanning $RootPath ... this may take a while on large drives.`n" -ForegroundColor DarkGray
$scanStart = Get-Date
$scan      = Get-AllFilesSafe -Path $RootPath
$elapsed   = (Get-Date) - $scanStart
$allFiles  = $scan.Files

Write-Host "Scan complete: $($allFiles.Count) files in $($scan.FolderCount) folders ($([math]::Round($elapsed.TotalSeconds,1))s)" -ForegroundColor Green
if ($scan.Skipped.Count -gt 0) {
    Write-Host "  $($scan.Skipped.Count) folder(s) skipped due to access errors (listed at end of report)" -ForegroundColor DarkYellow
}

# ── Single in-memory pass: build every aggregate from the one file list ────

$rootLen        = $RootPath.Length
$topFolderBytes = @{}
$userBytes      = @{}
$userSubBytes   = @{}   # key: "user|sub"
$typeBytes      = @{}
$typeCount      = @{}
$largeFiles     = [System.Collections.Generic.List[object]]::new()

foreach ($f in $allFiles) {
    $len = $f.Length
    $rel = $f.FullName.Substring($rootLen)
    $sep = $rel.IndexOf('\')
    $top = if ($sep -ge 0) { $rel.Substring(0, $sep) } else { $rel }

    if (-not $topFolderBytes.ContainsKey($top)) { $topFolderBytes[$top] = 0 }
    $topFolderBytes[$top] += $len

    if ($top -eq $UsersFolderName -and $sep -ge 0) {
        $afterTop = $rel.Substring($sep + 1)
        $sep2 = $afterTop.IndexOf('\')
        if ($sep2 -ge 0) {
            $user      = $afterTop.Substring(0, $sep2)
            $afterUser = $afterTop.Substring($sep2 + 1)
            $sep3      = $afterUser.IndexOf('\')
            $sub       = if ($sep3 -ge 0) { $afterUser.Substring(0, $sep3) } else { "(files in profile root)" }
        }
        else {
            $user = $afterTop
            $sub  = "(files in profile root)"
        }

        if (-not $userBytes.ContainsKey($user)) { $userBytes[$user] = 0 }
        $userBytes[$user] += $len

        $subKey = "$user|$sub"
        if (-not $userSubBytes.ContainsKey($subKey)) { $userSubBytes[$subKey] = 0 }
        $userSubBytes[$subKey] += $len

        $ext = if ($f.Extension) { $f.Extension.ToLower() } else { "(no ext)" }
        if (-not $typeBytes.ContainsKey($ext)) { $typeBytes[$ext] = 0; $typeCount[$ext] = 0 }
        $typeBytes[$ext] += $len
        $typeCount[$ext]++

        if ($len -ge ($MinFileSizeMB * 1MB)) {
            $largeFiles.Add($f)
        }
    }
}

# ── Section: Top-level folders ──────────────────────────────────────────────

Write-Host "`n━━━  TOP $TopFolders FOLDERS IN $RootPath  ━━━" -ForegroundColor Cyan

$topFolderList = $topFolderBytes.GetEnumerator() |
    Sort-Object Value -Descending |
    Select-Object -First $TopFolders

$maxFolder = ($topFolderList | Measure-Object Value -Maximum).Maximum
$rank = 1
foreach ($entry in $topFolderList) {
    $bar   = Show-Bar $entry.Value $maxFolder
    $label = "{0,3}. {1,-40} {2,10}  {3}" -f $rank, $entry.Key, (Format-Size $entry.Value), $bar
    $color = if ($rank -le 3) { "Red" } elseif ($rank -le 7) { "Yellow" } else { "White" }
    Write-Host $label -ForegroundColor $color
    $rank++
}

# ── Section: Per-user totals + sub-folder drill-down ────────────────────────

$userTotalsSorted = @()
if ($userBytes.Count -gt 0) {
    Write-Host "`n`n━━━  PER-USER STORAGE ($UsersFolderName)  ━━━" -ForegroundColor Cyan

    $userTotalsSorted = $userBytes.GetEnumerator() |
        Sort-Object Value -Descending |
        Select-Object -First $TopUsers

    $maxUser = ($userTotalsSorted | Measure-Object Value -Maximum).Maximum
    $rank = 1
    foreach ($u in $userTotalsSorted) {
        $bar   = Show-Bar $u.Value $maxUser
        $label = "{0,3}. {1,-20} {2,10}  {3}" -f $rank, $u.Key, (Format-Size $u.Value), $bar
        $color = if ($rank -le 2) { "Red" } elseif ($rank -le 4) { "Yellow" } else { "White" }
        Write-Host $label -ForegroundColor $color
        $rank++
    }

    Write-Host "`n`n━━━  LARGEST SUB-FOLDERS PER USER  ━━━" -ForegroundColor Cyan
    foreach ($u in $userTotalsSorted) {
        Write-Host "`n  👤 $($u.Key)  ($(Format-Size $u.Value) total)" -ForegroundColor Magenta

        $subEntries = $userSubBytes.GetEnumerator() |
            Where-Object { $_.Key.StartsWith("$($u.Key)|") } |
            Sort-Object Value -Descending |
            Select-Object -First $TopSubfolders

        $maxSub = ($subEntries | Measure-Object Value -Maximum).Maximum
        if ($subEntries) {
            foreach ($s in $subEntries) {
                $subName = $s.Key.Substring($u.Key.Length + 1)
                $bar     = Show-Bar $s.Value $maxSub 20
                $label   = "       {0,-30} {1,10}  {2}" -f $subName, (Format-Size $s.Value), $bar
                Write-Host $label -ForegroundColor Gray
            }
        }
        else {
            Write-Host "       (empty or inaccessible)" -ForegroundColor DarkGray
        }
    }
}

# ── Section: Largest individual files across all users ─────────────────────

if ($largeFiles.Count -gt 0) {
    Write-Host "`n`n━━━  TOP $TopFiles LARGEST FILES ACROSS ALL USERS (> ${MinFileSizeMB} MB)  ━━━" -ForegroundColor Cyan

    $largeFilesSorted = $largeFiles | Sort-Object Length -Descending | Select-Object -First $TopFiles
    $maxFile = ($largeFilesSorted | Measure-Object Length -Maximum).Maximum

    $rank = 1
    foreach ($f in $largeFilesSorted) {
        $bar     = Show-Bar $f.Length $maxFile
        $relPath = $f.FullName.Replace((Join-Path $RootPath $UsersFolderName), "~")
        $color   = if ($rank -le 3) { "Red" } elseif ($rank -le 7) { "Yellow" } else { "White" }
        $label   = "{0,3}. {1,10}  {2}  {3}" -f $rank, (Format-Size $f.Length), $bar, $relPath
        Write-Host $label -ForegroundColor $color
        $rank++
    }
}

# ── Section: File type breakdown ────────────────────────────────────────────

if ($typeBytes.Count -gt 0) {
    Write-Host "`n`n━━━  STORAGE BY FILE TYPE (across all users)  ━━━" -ForegroundColor Cyan

    $typeList = $typeBytes.GetEnumerator() |
        Sort-Object Value -Descending |
        Select-Object -First $TopFileTypes

    $maxType = ($typeList | Measure-Object Value -Maximum).Maximum
    foreach ($t in $typeList) {
        $bar   = Show-Bar $t.Value $maxType
        $label = "{0,-12} {1,6} files   {2,10}  {3}" -f $t.Key, $typeCount[$t.Key], (Format-Size $t.Value), $bar
        Write-Host $label -ForegroundColor White
    }
}

# ── Skipped folders (accuracy transparency) ─────────────────────────────────

if ($scan.Skipped.Count -gt 0) {
    Write-Host "`n`n━━━  SKIPPED FOLDERS (access denied) — $($scan.Skipped.Count) total  ━━━" -ForegroundColor DarkYellow
    $scan.Skipped | Select-Object -First 15 | ForEach-Object {
        Write-Host "  $_" -ForegroundColor DarkGray
    }
    if ($scan.Skipped.Count -gt 15) {
        Write-Host "  ... and $($scan.Skipped.Count - 15) more" -ForegroundColor DarkGray
    }
}

# ── Export ───────────────────────────────────────────────────────────────────

if ($ExportPath) {
    if (-not (Test-Path $ExportPath)) {
        New-Item -Path $ExportPath -ItemType Directory -Force | Out-Null
    }
    $ts = Get-Date -Format "yyyyMMdd_HHmm"

    $topFolderList |
        Select-Object @{N='Folder';E={$_.Key}}, @{N='Bytes';E={$_.Value}}, @{N='Size';E={Format-Size $_.Value}} |
        Export-Csv (Join-Path $ExportPath "TopFolders_$ts.csv") -NoTypeInformation

    if ($userTotalsSorted) {
        $userTotalsSorted |
            Select-Object @{N='User';E={$_.Key}}, @{N='Bytes';E={$_.Value}}, @{N='Size';E={Format-Size $_.Value}} |
            Export-Csv (Join-Path $ExportPath "UserTotals_$ts.csv") -NoTypeInformation

        $userSubBytes.GetEnumerator() |
            Select-Object `
                @{N='User';E={$_.Key.Split('|')[0]}}, `
                @{N='Subfolder';E={$_.Key.Split('|')[1]}}, `
                @{N='Bytes';E={$_.Value}}, `
                @{N='Size';E={Format-Size $_.Value}} |
            Export-Csv (Join-Path $ExportPath "UserSubfolders_$ts.csv") -NoTypeInformation
    }

    if ($largeFiles.Count -gt 0) {
        $largeFiles | Sort-Object Length -Descending |
            Select-Object Name, @{N='SizeBytes';E={$_.Length}}, @{N='Size';E={Format-Size $_.Length}}, Extension, FullName, LastWriteTime |
            Export-Csv (Join-Path $ExportPath "LargeFiles_$ts.csv") -NoTypeInformation
    }

    if ($typeBytes.Count -gt 0) {
        $typeBytes.GetEnumerator() |
            Select-Object @{N='Extension';E={$_.Key}}, @{N='FileCount';E={$typeCount[$_.Key]}}, @{N='Bytes';E={$_.Value}}, @{N='Size';E={Format-Size $_.Value}} |
            Sort-Object Bytes -Descending |
            Export-Csv (Join-Path $ExportPath "FileTypeBreakdown_$ts.csv") -NoTypeInformation
    }

    Write-Host "`n`nCSV reports exported to: $ExportPath" -ForegroundColor Green
}

Write-Host "`nDone.`n" -ForegroundColor Cyan
