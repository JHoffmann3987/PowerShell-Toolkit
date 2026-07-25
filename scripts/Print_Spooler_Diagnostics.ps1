<#
.SYNOPSIS
    Print Spooler Diagnostics - checks spooler health, stuck jobs, printer
    status, and (optionally) fixes the classic "stuck print queue" problem.

.DESCRIPTION
    - Checks the Print Spooler service status and start type
    - Lists installed printers with status, driver, and port
    - Lists queued print jobs and flags ones stuck longer than -StuckMinutes
    - Counts orphaned spool files in the spool directory (a common sign of
      a corrupted queue even when Get-PrintJob shows nothing)
    - Pulls recent PrintService event log errors
    - With -Fix: stops the spooler, clears the spool folder, restarts the
      spooler (the standard "stuck print queue" remediation). Requires
      Administrator and is NOT run unless you pass -Fix explicitly.

.PARAMETER StuckMinutes
    How long a job must be queued before being flagged as stuck (default: 10)

.PARAMETER Fix
    If set, performs the stop-spooler / clear-queue / start-spooler fix.
    Requires Administrator. Off by default - diagnostics only.

.EXAMPLE
    .\Print_Spooler_Diagnostics.ps1
.EXAMPLE
    .\Print_Spooler_Diagnostics.ps1 -Fix
#>

[CmdletBinding()]
param(
    [int]$StuckMinutes = 10,
    [switch]$Fix
)

$ErrorActionPreference = "SilentlyContinue"

function Write-Section {
    param([string]$Title)
    Write-Host "`n━━━  $Title  ━━━" -ForegroundColor Cyan
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

Clear-Host
Write-Host "`n╔══════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host   "║          PRINT SPOOLER DIAGNOSTICS                        ║" -ForegroundColor Cyan
Write-Host   "╚══════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host "  Computer: $env:COMPUTERNAME" -ForegroundColor DarkGray

if ($Fix -and -not $isAdmin) {
    Write-Host "`n  -Fix requires Administrator. Re-run this script elevated. Continuing in diagnostics-only mode.`n" -ForegroundColor Red
    $Fix = $false
}

# ── Spooler service status ──────────────────────────────────────────────────

Write-Section "SPOOLER SERVICE"
$spooler = Get-Service -Name Spooler
$color = if ($spooler.Status -eq 'Running') { "Green" } else { "Red" }
Write-Host "  Status: $($spooler.Status)   StartType: $($spooler.StartType)" -ForegroundColor $color

# ── Installed printers ──────────────────────────────────────────────────────

Write-Section "INSTALLED PRINTERS"
$printers = Get-Printer
if ($printers) {
    foreach ($p in $printers) {
        $color = switch ($p.PrinterStatus) {
            'Normal' { 'Green' }
            'Offline' { 'Red' }
            'Error' { 'Red' }
            default { 'Yellow' }
        }
        Write-Host ("  {0,-30} Status: {1,-10} Port: {2,-20} Driver: {3}" -f $p.Name, $p.PrinterStatus, $p.PortName, $p.DriverName) -ForegroundColor $color
    }
}
else {
    Write-Host "  No printers found." -ForegroundColor DarkGray
}

# ── Print queue / stuck jobs ─────────────────────────────────────────────────

Write-Section "PRINT QUEUE"
$anyJobs = $false
$stuckJobs = @()
foreach ($p in $printers) {
    $jobs = Get-PrintJob -PrinterName $p.Name -ErrorAction SilentlyContinue
    if ($jobs) {
        $anyJobs = $true
        Write-Host "`n  Printer: $($p.Name)  ($($jobs.Count) job(s) queued)" -ForegroundColor Magenta
        foreach ($j in $jobs) {
            $age = (Get-Date) - $j.SubmittedTime
            $isStuck = $age.TotalMinutes -ge $StuckMinutes
            if ($isStuck) { $stuckJobs += $j }
            $color = if ($isStuck) { "Red" } else { "White" }
            $flag  = if ($isStuck) { " <-- STUCK ($([math]::Round($age.TotalMinutes,1)) min)" } else { "" }
            Write-Host ("    Job {0,-6} {1,-30} {2,-12} Submitted: {3}{4}" -f $j.Id, $j.DocumentName, $j.JobStatus, $j.SubmittedTime, $flag) -ForegroundColor $color
        }
    }
}
if (-not $anyJobs) {
    Write-Host "  No jobs currently queued on any printer." -ForegroundColor Green
}
elseif ($stuckJobs) {
    Write-Host "`n  $($stuckJobs.Count) job(s) stuck longer than $StuckMinutes minute(s)." -ForegroundColor Red
}

# ── Orphaned spool files (queue can look empty via API but still be jammed) ─

Write-Section "SPOOL FOLDER"
$spoolDir = "$env:SystemRoot\System32\spool\PRINTERS"
if (Test-Path $spoolDir) {
    $spoolFiles = Get-ChildItem $spoolDir -File -ErrorAction SilentlyContinue
    $color = if ($spoolFiles.Count -gt 0 -and -not $anyJobs) { "Yellow" } else { "White" }
    Write-Host "  $($spoolFiles.Count) file(s) in $spoolDir" -ForegroundColor $color
    if ($spoolFiles.Count -gt 0 -and -not $anyJobs) {
        Write-Host "  NOTE: Files present here but Get-PrintJob shows no queue - classic sign of a jammed spooler." -ForegroundColor Yellow
    }
}

# ── Recent PrintService errors ──────────────────────────────────────────────

Write-Section "RECENT PRINT SERVICE ERRORS (last 3 days)"
$printErrors = Get-WinEvent -FilterHashtable @{
    LogName = 'Microsoft-Windows-PrintService/Admin'; Level = 2, 3; StartTime = (Get-Date).AddDays(-3)
} -ErrorAction SilentlyContinue
if ($printErrors) {
    foreach ($e in $printErrors | Select-Object -First 10) {
        $msg = ($e.Message -split "`n")[0]
        Write-Host "  $($e.TimeCreated)  $msg" -ForegroundColor DarkYellow
    }
}
else {
    Write-Host "  No recent PrintService errors found (or log not enabled)." -ForegroundColor Green
}

# ── Fix ──────────────────────────────────────────────────────────────────────

if ($Fix) {
    Write-Section "APPLYING FIX (stop spooler -> clear queue -> restart spooler)"
    try {
        Write-Host "  Stopping Spooler service..." -ForegroundColor DarkGray
        Stop-Service -Name Spooler -Force -ErrorAction Stop

        Write-Host "  Clearing spool folder..." -ForegroundColor DarkGray
        Get-ChildItem $spoolDir -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue

        Write-Host "  Starting Spooler service..." -ForegroundColor DarkGray
        Start-Service -Name Spooler -ErrorAction Stop

        $spoolerNow = Get-Service -Name Spooler
        Write-Host "  Done. Spooler status: $($spoolerNow.Status)" -ForegroundColor Green
        Write-Host "  All queued jobs were cleared - users will need to resend anything that was printing." -ForegroundColor Yellow
    }
    catch {
        Write-Host "  Fix failed: $($_.Exception.Message)" -ForegroundColor Red
    }
}
else {
    Write-Host "`nTip: re-run with -Fix (as Administrator) to stop the spooler, clear the queue, and restart it." -ForegroundColor DarkGray
}

Write-Host "`nDone.`n" -ForegroundColor Cyan
