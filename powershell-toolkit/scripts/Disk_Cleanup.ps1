# Clears Recycle Bin, Windows Temp, all user Temp folders
# Clears Windows Update download cache (stops/restarts the service)
# Clears Delivery Optimization cache
# Runs DISM component store cleanup
# Optionally shrinks the page file on machines with 16+ GB RAM
# Produces a single .txt report, no CSVs, no zip

$ErrorActionPreference = "SilentlyContinue"

$ReportRootPath = "C:\ITReports"
$TimeStamp = Get-Date -Format "yyyyMMdd_HHmmss"
$ReportPath = "$ReportRootPath\DiskCleanup_Report_$TimeStamp.txt"

if (!(Test-Path $ReportRootPath)) {
    New-Item -Path $ReportRootPath -ItemType Directory -Force | Out-Null
}

function Write-Report {
    param([string]$Text)
    $Text | Out-File -FilePath $ReportPath -Append -Encoding UTF8
}

function Get-FreeSpaceGB {
    $Drive = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
    return [math]::Round($Drive.FreeSpace / 1GB, 2)
}

function Remove-SafeFolderContents {
    param([string]$Path)

    if (Test-Path $Path) {
        Get-ChildItem -Path $Path -Force -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

        Write-Report "Cleaned: $Path"
    }
}

function Get-FolderSizeSafe {
    param([string]$Path)

    $TotalBytes = 0

    if (!(Test-Path $Path)) {
        return 0
    }

    Get-ChildItem -Path $Path -Force -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object {
            ($_.FullName -notlike "*.ost") -and
            ($_.FullName -notlike "*.pst") -and
            ($_.FullName -notlike "*\Documents\*") -and
            ($_.FullName -notlike "*\Desktop\*") -and
            ($_.FullName -notlike "*\Downloads\*") -and
            ($_.FullName -notlike "*\Pictures\*") -and
            ($_.FullName -notlike "*\Videos\*") -and
            ($_.FullName -notlike "*\OneDrive*")
        } |
        ForEach-Object {
            $TotalBytes += $_.Length
        }

    return [math]::Round($TotalBytes / 1GB, 2)
}

$StartFree = Get-FreeSpaceGB

Write-Report "Conservative Disk Cleanup Report"
Write-Report "Computer: $env:COMPUTERNAME"
Write-Report "Started: $(Get-Date)"
Write-Report "Free space before cleanup: $StartFree GB"
Write-Report ""

Write-Report "Cleanup Actions"
Write-Report "---------------"

try {
    Clear-RecycleBin -Force -ErrorAction SilentlyContinue
    Write-Report "Recycle Bin cleared for all available drives."
} catch {
    Write-Report "Recycle Bin cleanup failed or unavailable."
}

Remove-SafeFolderContents "C:\Windows\Temp"

$UserProfiles = Get-ChildItem "C:\Users" -Directory -Force -ErrorAction SilentlyContinue | Where-Object {
    $_.Name -notin @("Public", "Default", "Default User", "All Users")
}

foreach ($Profile in $UserProfiles) {
    Remove-SafeFolderContents "$($Profile.FullName)\AppData\Local\Temp"
}

Write-Report ""
Write-Report "Windows Update Cache Cleanup"
Write-Report "----------------------------"

try {
    Stop-Service wuauserv -Force -ErrorAction SilentlyContinue
    Stop-Service bits -Force -ErrorAction SilentlyContinue

    Remove-SafeFolderContents "C:\Windows\SoftwareDistribution\Download"

    Start-Service bits -ErrorAction SilentlyContinue
    Start-Service wuauserv -ErrorAction SilentlyContinue

    Write-Report "Windows Update download cache cleaned."
} catch {
    Write-Report "Windows Update cache cleanup failed or partially completed."
}

try {
    Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue
    Write-Report "Delivery Optimization cache cleaned."
} catch {
    Write-Report "Delivery Optimization cleanup unavailable or failed."
}

Write-Report ""
Write-Report "Windows Component Store Cleanup"
Write-Report "-------------------------------"

try {
    $DismOutput = DISM.exe /Online /Cleanup-Image /StartComponentCleanup 2>&1
    Write-Report "DISM StartComponentCleanup executed."
    foreach ($Line in $DismOutput) {
        Write-Report $Line
    }
} catch {
    Write-Report "DISM component cleanup failed or unavailable."
}

Write-Report ""
Write-Report "Page File Adjustment"
Write-Report "--------------------"

try {
    $PageUsage = Get-CimInstance Win32_PageFileUsage |
        Where-Object { $_.Name -like "C:\*" } |
        Select-Object -First 1

    $ComputerSystem = Get-CimInstance Win32_ComputerSystem
    $TotalRamGB = [math]::Round($ComputerSystem.TotalPhysicalMemory / 1GB, 2)

    Write-Report "Detected RAM: $TotalRamGB GB"

    if ($PageUsage -and $PageUsage.AllocatedBaseSize -gt 4096 -and $TotalRamGB -ge 16) {
        $CurrentMB = [int]$PageUsage.AllocatedBaseSize
        $NewMB = [int]([math]::Round($CurrentMB * 0.70))

        if ($NewMB -lt 4096) {
            $NewMB = 4096
        }

        Set-CimInstance -InputObject $ComputerSystem -Property @{
            AutomaticManagedPagefile = $false
        } | Out-Null

        Get-CimInstance Win32_PageFileSetting |
            Remove-CimInstance -ErrorAction SilentlyContinue

        New-CimInstance -ClassName Win32_PageFileSetting -Property @{
            Name = "C:\pagefile.sys"
            InitialSize = [uint32]$NewMB
            MaximumSize = [uint32]$NewMB
        } | Out-Null

        Write-Report "Current page file allocation: $CurrentMB MB"
        Write-Report "New configured page file size: $NewMB MB"
        Write-Report "Page file change will fully apply after next reboot. No reboot performed."
    } else {
        Write-Report "Page file was not changed."
        Write-Report "Reason: unavailable, already 4096 MB or less, or system has less than 16 GB RAM."
    }
} catch {
    Write-Report "Page file adjustment failed."
}

Write-Report ""
Write-Report "Largest Top Level Folders on C:"
Write-Report "-------------------------------"

$ExcludedRootFolders = @(
    "C:\Program Files",
    "C:\Program Files (x86)",
    "C:\Windows\WinSxS",
    "C:\System Volume Information",
    "C:\Recovery",
    "C:\`$Recycle.Bin",
    "C:\Documents and Settings"
)

$RootFolders = Get-ChildItem -Path "C:\" -Directory -Force -ErrorAction SilentlyContinue |
    Where-Object {
        $ExcludedRootFolders -notcontains $_.FullName
    }

$LargestFolders = foreach ($Folder in $RootFolders) {
    [PSCustomObject]@{
        Folder = $Folder.FullName
        SizeGB = Get-FolderSizeSafe -Path $Folder.FullName
    }
}

$LargestFolders |
    Sort-Object SizeGB -Descending |
    Select-Object -First 25 |
    ForEach-Object {
        Write-Report "$($_.SizeGB) GB`t$($_.Folder)"
    }

Write-Report ""
Write-Report "Largest Second-Level Folders on C:"
Write-Report "----------------------------------"

$SecondLevelFolders = foreach ($Root in $RootFolders) {
    Get-ChildItem -Path $Root.FullName -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object {
            $_.FullName -notlike "C:\Program Files*" -and
            $_.FullName -notlike "*\Documents*" -and
            $_.FullName -notlike "*\Desktop*" -and
            $_.FullName -notlike "*\Downloads*" -and
            $_.FullName -notlike "*\Pictures*" -and
            $_.FullName -notlike "*\Videos*" -and
            $_.FullName -notlike "*\OneDrive*"
        }
}

$SecondLevelResults = foreach ($Folder in $SecondLevelFolders) {
    [PSCustomObject]@{
        Folder = $Folder.FullName
        SizeGB = Get-FolderSizeSafe -Path $Folder.FullName
    }
}

$SecondLevelResults |
    Sort-Object SizeGB -Descending |
    Select-Object -First 50 |
    ForEach-Object {
        Write-Report "$($_.SizeGB) GB`t$($_.Folder)"
    }

Write-Report ""
Write-Report "OneDrive Folder Size Report Only"
Write-Report "--------------------------------"
Write-Report "No OneDrive files were deleted."

foreach ($Profile in $UserProfiles) {
    Get-ChildItem $Profile.FullName -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like "OneDrive*" } |
        ForEach-Object {
            $Size = Get-FolderSizeSafe $_.FullName
            Write-Report "$Size GB`t$($_.FullName)"
        }
}

$EndFree = Get-FreeSpaceGB
$Recovered = [math]::Round($EndFree - $StartFree, 2)

Write-Report ""
Write-Report "Completed: $(Get-Date)"
Write-Report "Free space after cleanup: $EndFree GB"
Write-Report "Estimated space recovered: $Recovered GB"
Write-Report ""
Write-Report "Report saved to: $ReportPath"

Write-Output "Cleanup completed."
Write-Output "Free space before: $StartFree GB"
Write-Output "Free space after: $EndFree GB"
Write-Output "Estimated recovered: $Recovered GB"
Write-Output "Report saved to: $ReportPath"