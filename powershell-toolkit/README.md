# PowerShell IT Toolkit

A collection of PowerShell scripts I've built for day-to-day IT support, system diagnostics, and network discovery. Most were written to solve a specific recurring problem in an MSP environment, then generalized for reuse.

## Scripts

| Script | Purpose |
|---|---|
| [`Network_Scan.ps1`](scripts/Network_Scan.ps1) | Multi-threaded subnet scanner — pings a /24, resolves hostnames, checks configurable TCP ports, and looks up NIC manufacturer via ARP/MAC + the macvendors.com API. Auto-detects the local subnet if none is given. |
| [`Storage_Analyzer.ps1`](scripts/Storage_Analyzer.ps1) | Combined disk & per-user storage analyzer — walks the target drive once and derives drive summary, top-level folder sizes, per-user totals, largest sub-folders, largest individual files, and storage-by-file-type from a single in-memory pass (rewritten from an earlier version that re-scanned the same tree 4-5 times). Handles access-denied folders gracefully and reports what was skipped. |
| [`System_Information.ps1`](scripts/System_Information.ps1) | Comprehensive system inventory — hardware, OS, network, security, and running processes in one report, with a JSON export snapshot. |
| [`Print_Spooler_Diagnostics.ps1`](scripts/Print_Spooler_Diagnostics.ps1) | Diagnoses the classic "stuck print queue" problem — checks spooler service health, installed printers, queued/stuck jobs, orphaned spool files, and recent PrintService event log errors. Optional `-Fix` flag performs the stop/clear/restart remediation (off by default). |
| [`Get-PendingUpdates.ps1`](scripts/Get-PendingUpdates.ps1) | Queries the Windows Update Agent (COM API) for pending updates — severity, KB numbers, download size, and reboot requirements. Built for unattended RMM execution. |
| [`Get-EventLogs_7_Days.ps1`](scripts/Get-EventLogs_7_Days.ps1) | Exports Application/System/Security/PowerShell/TaskScheduler/WindowsUpdate event logs to `.evtx` files for the last N hours (default 7 days). |
| [`Get-EventLogs_7_Days_Critcals_and_Errors_Only.ps1`](scripts/Get-EventLogs_7_Days_Critcals_and_Errors_Only.ps1) | Same as above, filtered to Critical/Error-level events only — useful when you just need the signal, not every log entry. |
| [`Disk_Cleanup.ps1`](scripts/Disk_Cleanup.ps1) | Conservative disk cleanup — clears Recycle Bin, Windows Temp, per-user Temp folders, Windows Update cache, and Delivery Optimization cache; runs DISM component cleanup; optionally right-sizes the page file on 16GB+ RAM systems. Produces a single text report. |
| [`Cleanable_Disk_Space_Report.ps1`](scripts/Cleanable_Disk_Space_Report.ps1) | Quick report of exactly how much space common cache/temp locations (Windows Temp, Recycle Bin, Update cache, browser caches) are using, without deleting anything. |
| [`Installer_Folder_Cleanup.ps1`](scripts/Installer_Folder_Cleanup.ps1) | Finds orphaned `.msi`/`.msp` files in `C:\Windows\Installer` that are safe to delete — cross-references the Windows Installer registry to avoid touching anything still referenced, with a configurable keyword allowlist to protect specific applications by name. Outputs full CSV reports before deleting anything. |
| [`Get-DriveSizeReport.ps1`](scripts/Get-DriveSizeReport.ps1) | Reports top-level `C:\` folder sizes in parallel using background jobs, sorted largest-first. |
| [`List_Installed_Apps.ps1`](scripts/List_Installed_Apps.ps1) | One-liner: lists every installed application (name, version, publisher, install date) from the registry uninstall keys. |
| [`Windows_Version.ps1`](scripts/Windows_Version.ps1) | One-liner: reports Windows product name, display version, build, and UBR, and correctly distinguishes Windows 10 vs. 11 by build number. |
| [`File_Search_by_Partial_Name.ps1`](scripts/File_Search_by_Partial_Name.ps1) | Recursively searches a drive/folder for files whose name contains a given substring, skipping noisy system folders by default. Optional CSV export. |
| [`Search_for_File_Extension.ps1`](scripts/Search_for_File_Extension.ps1) | Same idea, but searches by file extension (e.g. find every `.bak` file on a drive). |
| [`Specific_File_Locator.ps1`](scripts/Specific_File_Locator.ps1) | Finds every copy of an exact file name across a drive, using `-Include` so names with spaces/special characters still match reliably. |
| [`User_Folder_Sizes.ps1`](scripts/User_Folder_Sizes.ps1) | Quick one-liner: reports every user profile folder under `C:\Users` sorted by size. |
| [`Watch-OfficeInstall.ps1`](scripts/Watch-OfficeInstall.ps1) | Companion monitor script — run in a separate window during an Office 365 deployment to track install phase (ODT download → extraction → Click-to-Run install → complete) in real time. |

## Conventions

Most scripts here follow a few shared patterns:

- Standard `param()` blocks with sensible defaults, so every script also works with zero arguments
- Optional `-ExportCsv` / CSV output for anything that produces a result set
- Colored console output (`Write-Host -ForegroundColor`) to make status/success/failure obvious at a glance
- Destructive actions (deletes, service restarts) are either off by default behind an explicit switch (`-Fix`), or produce a dry-run report before anything is removed

## Requirements

Windows PowerShell 5.1 or PowerShell 7+. A few scripts (`Network_Scan.ps1`, `Installer_Folder_Cleanup.ps1`) benefit from being run as Administrator for full results.

## Usage

Clone the repo and run any script directly:

```powershell
git clone https://github.com/JHoffmann3987/PowerShell-Toolkit.git
cd PowerShell-Toolkit/scripts
.\Network_Scan.ps1 -Subnet "10.1.11" -Ports 22,80,443,445,3389 -ExportPath "C:\Temp\scan.csv"
```

See each script's header comment (`.SYNOPSIS` / `.DESCRIPTION` / `.EXAMPLE`) for full parameter details.
