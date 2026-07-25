<#
.SYNOPSIS
    Pulls Windows Event Logs from the local PC and saves them to C:\ITReports.

.DESCRIPTION
    Exports Application, System, and Security event logs as .evtx files
    into a timestamped subfolder under C:\ITReports. Filters to Critical (Level 1)
    and Error (Level 2) events only, within the last N hours.

.PARAMETER Hours
    How many hours back to include. Default is 168 (7 days). Set to 0 to export all.

.PARAMETER OutputPath
    Root folder to save logs. Default is C:\ITReports.

.PARAMETER ComputerName
    Target computer. Defaults to the local machine.

.EXAMPLE
    .\Get-EventLogs.ps1
    .\Get-EventLogs.ps1 -Hours 48
    .\Get-EventLogs.ps1 -Hours 72 -ComputerName CLIENT-PC01
#>

[CmdletBinding()]
param (
    [int]$Hours       = 168,
    [string]$OutputPath   = "C:\ITReports",
    [string]$ComputerName = $env:COMPUTERNAME
)

# ── Setup ────────────────────────────────────────────────────────────────────

$timestamp  = Get-Date -Format "yyyy-MM-dd_HH-mm-ss"
$savePath   = Join-Path $OutputPath "$ComputerName`_$timestamp"

if (-not (Test-Path $savePath)) {
    New-Item -ItemType Directory -Path $savePath -Force | Out-Null
}

Write-Host "`n=== Event Log Collector ===" -ForegroundColor Cyan
Write-Host "Target   : $ComputerName"
Write-Host "Save to  : $savePath"
Write-Host "Filter   : Critical + Error events only"
if ($Hours -gt 0) {
    Write-Host "Range    : Last $Hours hours"
} else {
    Write-Host "Range    : All available events"
}
Write-Host ""

# ── Log Sources to Export ────────────────────────────────────────────────────

$logSources = @(
    "Application",
    "System",
    "Security",
    "Microsoft-Windows-PowerShell/Operational",
    "Microsoft-Windows-TaskScheduler/Operational",
    "Microsoft-Windows-WindowsUpdateClient/Operational"
)

# ── Export Function ──────────────────────────────────────────────────────────

function Export-EventLog {
    param (
        [string]$LogName,
        [string]$DestinationFolder,
        [int]$FilterHours
    )

    # Build a safe filename from the log name
    $safeName = $LogName -replace "[/\\]", "_"
    $outFile  = Join-Path $DestinationFolder "$safeName.evtx"

    try {
        if ($FilterHours -gt 0) {
            $startTime = (Get-Date).AddHours(-$FilterHours)
            $filter = @{
                LogName   = $LogName
                StartTime = $startTime
                Level     = @(1, 2)   # 1 = Critical, 2 = Error
            }
        } else {
            $filter = @{
                LogName = $LogName
                Level   = @(1, 2)     # 1 = Critical, 2 = Error
            }
        }

        # Check if log exists / has events
        $events = Get-WinEvent -FilterHashtable $filter -ErrorAction Stop

        if ($null -eq $events -or $events.Count -eq 0) {
            Write-Host "  [SKIP]  $LogName — no Critical/Error events in range" -ForegroundColor DarkGray
            return
        }

        # Export to .evtx via wevtutil (preserves native format)
        # XPath query: filter by time AND level (1=Critical, 2=Error)
        if ($FilterHours -gt 0) {
            $startISO   = $startTime.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ss.000Z")
            $xpathQuery = "*[System[(Level=1 or Level=2) and TimeCreated[@SystemTime>='$startISO']]]"
            wevtutil epl $LogName $outFile /q:$xpathQuery /ow:true 2>$null
        } else {
            $xpathQuery = "*[System[(Level=1 or Level=2)]]"
            wevtutil epl $LogName $outFile /q:$xpathQuery /ow:true 2>$null
        }

        $sizeMB = [math]::Round((Get-Item $outFile).Length / 1MB, 2)
        Write-Host "  [OK]    $LogName — $($events.Count) events → $safeName.evtx ($sizeMB MB)" -ForegroundColor Green

    } catch [System.Exception] {
        if ($_.Exception.Message -match "No events were found") {
            Write-Host "  [SKIP]  $LogName — no events in range" -ForegroundColor DarkGray
        } elseif ($_.Exception.Message -match "not found|does not exist") {
            Write-Host "  [SKIP]  $LogName — log not present on this system" -ForegroundColor DarkGray
        } else {
            Write-Host "  [FAIL]  $LogName — $($_.Exception.Message)" -ForegroundColor Red
        }
    }
}

# ── Run Exports ──────────────────────────────────────────────────────────────

foreach ($log in $logSources) {
    Export-EventLog -LogName $log -DestinationFolder $savePath -FilterHours $Hours
}

# ── Summary ──────────────────────────────────────────────────────────────────

$files     = Get-ChildItem $savePath -Filter "*.evtx"
$totalSize = [math]::Round(($files | Measure-Object -Property Length -Sum).Sum / 1MB, 2)

Write-Host ""
Write-Host "=== Done ===" -ForegroundColor Cyan
Write-Host "Saved $($files.Count) log file(s) — $totalSize MB total"
Write-Host "Location: $savePath"
Write-Host ""
