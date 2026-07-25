# Watch-OfficeInstall.ps1
# Monitors the progress of the Office 365 install script every 15 seconds.
# Run this in a SEPARATE PowerShell window while the install script is running.

$OfficeInstallPath = "$env:TEMP\Office365Install"
$CheckInterval     = 15
$MaxWaitMinutes    = 60
$MaxChecks         = ($MaxWaitMinutes * 60) / $CheckInterval

Write-Output "========================================"
Write-Output " Office 365 Install Progress Monitor"
Write-Output " Checking every $CheckInterval seconds"
Write-Output " Max wait: $MaxWaitMinutes minutes"
Write-Output "========================================"
Write-Output ""

function Get-OfficeInstallStatus {
    $Status = [ordered]@{
        Timestamp        = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        Phase            = "Not started"
        TempFolderExists = $false
        FilesPresent     = @()
        ODTDownloaded    = $false
        SetupExtracted   = $false
        OfficeInstalling = $false
        OfficeInstalled  = $false
        ProcessRunning   = $null
        TempFolderSizeMB = 0
    }

    # Check if temp install folder exists
    if (Test-Path $OfficeInstallPath) {
        $Status.TempFolderExists = $true

        # Get files in the temp folder
        $Files = Get-ChildItem -Path $OfficeInstallPath -File -ErrorAction SilentlyContinue
        $Status.FilesPresent = $Files | ForEach-Object { $_.Name }

        # Folder size
        $Bytes = ($Files | Measure-Object Length -Sum).Sum
        $Status.TempFolderSizeMB = [math]::Round($Bytes / 1MB, 1)

        # ODT exe downloaded
        if ($Files | Where-Object { $_.Name -eq "ODTSetup.exe" }) {
            $Status.ODTDownloaded = $true
        }

        # Setup.exe extracted (ODT ran successfully)
        if ($Files | Where-Object { $_.Name -eq "Setup.exe" }) {
            $Status.SetupExtracted = $true
        }

        # XML config present
        if ($Files | Where-Object { $_.Name -eq "OfficeInstall.xml" }) {
            # xml is there - install was configured
        }
    }

    # Check for running processes
    $ODTProcess   = Get-Process -Name "ODTSetup"  -ErrorAction SilentlyContinue
    $SetupProcess = Get-Process -Name "Setup"      -ErrorAction SilentlyContinue
    $OfficeC2R    = Get-Process -Name "OfficeC2RClient" -ErrorAction SilentlyContinue

    if ($ODTProcess) {
        $Status.ProcessRunning = "ODTSetup.exe (extracting deployment tool)"
        $Status.Phase = "Downloading/Extracting ODT"
    }
    elseif ($SetupProcess) {
        $Status.ProcessRunning = "Setup.exe (Office install running)"
        $Status.Phase = "Downloading and Installing Office"
        $Status.OfficeInstalling = $true
    }
    elseif ($OfficeC2R) {
        $Status.ProcessRunning = "OfficeC2RClient.exe (Click-to-Run installing)"
        $Status.Phase = "Office Click-to-Run in progress"
        $Status.OfficeInstalling = $true
    }

    # Check registry for completed install
    $RegPaths = @(
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\Software\Wow6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    foreach ($RegPath in $RegPaths) {
        $Found = Get-ItemProperty $RegPath -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -like "*Microsoft 365*" }
        if ($Found) {
            $Status.OfficeInstalled = $true
            $Status.Phase = "COMPLETE - Microsoft 365 installed"
            break
        }
    }

    # Determine phase if not already set by a running process
    if ($Status.Phase -eq "Not started") {
        if ($Status.TempFolderExists -and $Status.FilesPresent.Count -gt 0) {
            $Status.Phase = "Preparing / Downloading ODT"
        }
        elseif ($Status.TempFolderExists) {
            $Status.Phase = "Install folder created, waiting..."
        }
    }

    return $Status
}

$Check = 0
$Done  = $false

while ($Check -lt $MaxChecks -and -not $Done) {
    $Check++
    $S = Get-OfficeInstallStatus

    Write-Output "--- Check #$Check @ $($S.Timestamp) ---"
    Write-Output "  Phase            : $($S.Phase)"
    Write-Output "  Temp folder      : $(if ($S.TempFolderExists) { "Exists ($($S.TempFolderSizeMB) MB)" } else { "Not found yet" })"
    Write-Output "  Files present    : $(if ($S.FilesPresent.Count -gt 0) { $S.FilesPresent -join ', ' } else { 'None' })"
    Write-Output "  ODT downloaded   : $($S.ODTDownloaded)"
    Write-Output "  Setup extracted  : $($S.SetupExtracted)"
    Write-Output "  Process running  : $(if ($S.ProcessRunning) { $S.ProcessRunning } else { 'None detected' })"
    Write-Output "  Office installed : $($S.OfficeInstalled)"
    Write-Output ""

    if ($S.OfficeInstalled) {
        Write-Output "========================================"
        Write-Output " SUCCESS: Microsoft 365 is installed!"
        Write-Output "========================================"
        $Done = $true
        break
    }

    if ($Check -lt $MaxChecks -and -not $Done) {
        Write-Output "  Next check in $CheckInterval seconds..."
        Write-Output ""
        Start-Sleep -Seconds $CheckInterval
    }
}

if (-not $Done) {
    Write-Output "========================================"
    Write-Output " TIMEOUT: Office install not detected"
    Write-Output " after $MaxWaitMinutes minutes."
    Write-Output " Check the install script for errors."
    Write-Output "========================================"
}
