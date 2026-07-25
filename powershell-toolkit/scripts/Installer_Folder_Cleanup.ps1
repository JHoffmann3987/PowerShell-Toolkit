#Requires -RunAsAdministrator
<#
Windows Installer Orphan Cleanup - SQL Safe Delete

Purpose:
- Scan C:\Windows\Installer for old .MSI and .MSP files
- Build a protected list from Windows Installer registry references
- Protect anything SQL / FullText related, plus any custom keywords you add
- Delete only orphaned installer cache files that are NOT registered and NOT SQL-related
- Output full report, CSVs, and zip to C:\ITReports

Important:
- This script only targets C:\Windows\Installer .msi/.msp files older than the configured age.
- It does not delete SQL-associated files even if they appear orphaned.
- It does not delete currently registered installer cache files.

Run as Administrator.
#>

$ErrorActionPreference = "Continue"

# -----------------------------
# Settings
# -----------------------------

$InstallerPath = "C:\Windows\Installer"
$MinimumAgeDays = 30
$DeleteOrphans = $true

$Stamp = Get-Date -Format "yyyyMMdd_HHmmss"
$Root = "C:\ITReports"
$Out = Join-Path $Root "WindowsInstaller_OrphanCleanup_SQLSAFE_$Stamp"
$Log = Join-Path $Out "WindowsInstaller_OrphanCleanup_SQLSAFE_$Stamp.txt"

$AllInstallerCsv = Join-Path $Out "All_Installer_Files.csv"
$RegisteredRefsCsv = Join-Path $Out "Registered_Installer_References.csv"
$ProtectedSqlCsv = Join-Path $Out "Protected_SQL_DoNotDelete.csv"
$OrphanCandidatesCsv = Join-Path $Out "Orphan_Candidates_NonSQL.csv"
$DeletedCsv = Join-Path $Out "Deleted_Orphans_NonSQL.csv"
$SkippedCsv = Join-Path $Out "Skipped_Protected_Or_Registered.csv"
$ZipPath = "$Out.zip"

New-Item -ItemType Directory -Path $Out -Force | Out-Null

function Write-Log {
    param(
        [string]$Message = "",
        [string]$Level = "INFO"
    )

    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') [$Level] $Message"
    Write-Host $line
    Add-Content -Path $Log -Value $line
}

function Get-DriveFreeGB {
    try {
        $Drive = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
        return [math]::Round($Drive.FreeSpace / 1GB, 2)
    }
    catch {
        return $null
    }
}

function Get-FolderSizeGB {
    param([string]$Path)

    if (-not (Test-Path $Path)) {
        return $null
    }

    try {
        $Bytes = (Get-ChildItem -LiteralPath $Path -Force -File -ErrorAction SilentlyContinue |
            Measure-Object Length -Sum).Sum

        if ($null -eq $Bytes) {
            $Bytes = 0
        }

        return [math]::Round($Bytes / 1GB, 2)
    }
    catch {
        return $null
    }
}

function Normalize-PathString {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return $null
    }

    try {
        return ([System.IO.Path]::GetFullPath($Path)).ToLowerInvariant()
    }
    catch {
        return $Path.ToLowerInvariant()
    }
}

function Test-IsSqlAssociated {
    param(
        [string]$FullName,
        [string]$Name
    )

    $Text = "$FullName $Name"

    $SqlProtectionPatterns = @(
        "sql",
        "mssql",
        "sqlserver",
        "sql server",
        "sqlexpr",
        "sqlexpradv",
        "microsoft sql server",
        "fulltext",
        "full text",
        "fts",
        # Add any other application-specific keywords your environment needs to protect below:
        # "yourappname",
        "setup bootstrap",
        "sqlsetup",
        "sqlwriter",
        "sqlbrowser",
        "reportserver"
    )

    foreach ($Pattern in $SqlProtectionPatterns) {
        if ($Text -match [regex]::Escape($Pattern)) {
            return $true
        }
    }

    return $false
}

function Get-SqlProtectionReason {
    param(
        [string]$FullName,
        [string]$Name
    )

    $Text = "$FullName $Name"
    $Reasons = New-Object System.Collections.Generic.List[string]

    $SqlProtectionPatterns = @(
        "sql",
        "mssql",
        "sqlserver",
        "sql server",
        "sqlexpr",
        "sqlexpradv",
        "microsoft sql server",
        "fulltext",
        "full text",
        "fts",
        # Add any other application-specific keywords your environment needs to protect below:
        # "yourappname",
        "setup bootstrap",
        "sqlsetup",
        "sqlwriter",
        "sqlbrowser",
        "reportserver"
    )

    foreach ($Pattern in $SqlProtectionPatterns) {
        if ($Text -match [regex]::Escape($Pattern)) {
            $Reasons.Add($Pattern)
        }
    }

    if ($Reasons.Count -eq 0) {
        return ""
    }

    return (($Reasons | Select-Object -Unique) -join "; ")
}

function Get-RegistryInstallerReferences {
    $Found = New-Object System.Collections.Generic.List[object]

    $RegistryRoots = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Installer",
        "HKLM:\SOFTWARE\Classes\Installer",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Installer"
    )

    foreach ($RootKey in $RegistryRoots) {
        if (-not (Test-Path $RootKey)) {
            continue
        }

        Write-Log "Scanning registry root: $RootKey"

        try {
            Get-ChildItem -Path $RootKey -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
                $KeyPath = $_.PsPath

                try {
                    $Props = Get-ItemProperty -Path $KeyPath -ErrorAction SilentlyContinue

                    foreach ($Prop in $Props.PSObject.Properties) {
                        if ($Prop.Name -match "^PS") {
                            continue
                        }

                        $Value = $Prop.Value

                        if ($null -eq $Value) {
                            continue
                        }

                        $ValuesToCheck = @()

                        if ($Value -is [array]) {
                            $ValuesToCheck += $Value
                        }
                        else {
                            $ValuesToCheck += $Value
                        }

                        foreach ($Item in $ValuesToCheck) {
                            if ($Item -isnot [string]) {
                                continue
                            }

                            if ($Item -match "\.msi$|\.msp$|\\Installer\\") {
                                $Expanded = [Environment]::ExpandEnvironmentVariables($Item)

                                if ($Expanded -match "^[A-Za-z]:\\") {
                                    $Norm = Normalize-PathString -Path $Expanded

                                    $Found.Add([PSCustomObject]@{
                                        RegistryRoot = $RootKey
                                        RegistryKey  = $KeyPath
                                        Property     = $Prop.Name
                                        RawValue     = $Item
                                        FullPath     = $Expanded
                                        Normalized   = $Norm
                                        FileName     = Split-Path $Expanded -Leaf
                                    })
                                }
                                elseif ($Expanded -match "^[A-Za-z0-9]+\.msi$|^[A-Za-z0-9]+\.msp$") {
                                    $Full = Join-Path $InstallerPath $Expanded
                                    $Norm = Normalize-PathString -Path $Full

                                    $Found.Add([PSCustomObject]@{
                                        RegistryRoot = $RootKey
                                        RegistryKey  = $KeyPath
                                        Property     = $Prop.Name
                                        RawValue     = $Item
                                        FullPath     = $Full
                                        Normalized   = $Norm
                                        FileName     = Split-Path $Full -Leaf
                                    })
                                }
                            }
                        }
                    }
                }
                catch {}
            }
        }
        catch {
            Write-Log "Failed scanning registry root $RootKey : $($_.Exception.Message)" "WARN"
        }
    }

    return $Found
}

# -----------------------------
# Start
# -----------------------------

Write-Log "===== Windows Installer Orphan Cleanup SQLSAFE Started ====="
Write-Log "Computer: $env:COMPUTERNAME"
Write-Log "Installer folder: $InstallerPath"
Write-Log "Minimum age: $MinimumAgeDays days"
Write-Log "Delete mode: $DeleteOrphans"
Write-Log "Output: $Out"

if (-not (Test-Path $InstallerPath)) {
    Write-Log "Installer path not found: $InstallerPath" "ERROR"
    exit 1
}

$FreeBefore = Get-DriveFreeGB
$InstallerSizeBefore = Get-FolderSizeGB -Path $InstallerPath

Write-Log "Free space before: $FreeBefore GB"
Write-Log "Installer folder size before: $InstallerSizeBefore GB"

Write-Log ""
Write-Log "Collecting registered Windows Installer package references..."

$RegisteredRefs = Get-RegistryInstallerReferences

$RegisteredRefs |
    Sort-Object Normalized -Unique |
    Export-Csv -Path $RegisteredRefsCsv -NoTypeInformation -Force

$RegisteredNormalized = New-Object "System.Collections.Generic.HashSet[string]"

foreach ($Ref in $RegisteredRefs) {
    if (-not [string]::IsNullOrWhiteSpace($Ref.Normalized)) {
        [void]$RegisteredNormalized.Add($Ref.Normalized)
    }
}

Write-Log "Registered installer file references found: $($RegisteredNormalized.Count)"

Write-Log ""
Write-Log "Scanning installer folder for .MSI and .MSP files older than $MinimumAgeDays days..."

$Cutoff = (Get-Date).AddDays(-$MinimumAgeDays)

$InstallerFiles = Get-ChildItem -LiteralPath $InstallerPath -Force -File -ErrorAction SilentlyContinue |
    Where-Object {
        $_.Extension -in @(".msi", ".msp") -and
        $_.LastWriteTime -lt $Cutoff
    } |
    ForEach-Object {
        $Norm = Normalize-PathString -Path $_.FullName
        $IsRegistered = $RegisteredNormalized.Contains($Norm)
        $IsSql = Test-IsSqlAssociated -FullName $_.FullName -Name $_.Name
        $SqlReason = Get-SqlProtectionReason -FullName $_.FullName -Name $_.Name

        [PSCustomObject]@{
            Name              = $_.Name
            FullName          = $_.FullName
            Normalized        = $Norm
            Extension         = $_.Extension
            SizeGB            = [math]::Round($_.Length / 1GB, 4)
            SizeMB            = [math]::Round($_.Length / 1MB, 2)
            Length            = $_.Length
            Created           = $_.CreationTime
            LastWrite         = $_.LastWriteTime
            LastAccess        = $_.LastAccessTime
            Registered        = $IsRegistered
            SqlAssociated     = $IsSql
            SqlProtectionNote = $SqlReason
            DeleteEligible    = (-not $IsRegistered -and -not $IsSql)
        }
    }

$InstallerFiles |
    Sort-Object SizeMB -Descending |
    Export-Csv -Path $AllInstallerCsv -NoTypeInformation -Force

$ProtectedSql = $InstallerFiles |
    Where-Object { $_.SqlAssociated -eq $true } |
    Sort-Object SizeMB -Descending

$ProtectedSql |
    Export-Csv -Path $ProtectedSqlCsv -NoTypeInformation -Force

$OrphanCandidates = $InstallerFiles |
    Where-Object { $_.DeleteEligible -eq $true } |
    Sort-Object SizeMB -Descending

$OrphanCandidates |
    Export-Csv -Path $OrphanCandidatesCsv -NoTypeInformation -Force

$Skipped = $InstallerFiles |
    Where-Object { $_.DeleteEligible -eq $false } |
    Sort-Object SizeMB -Descending

$Skipped |
    Export-Csv -Path $SkippedCsv -NoTypeInformation -Force

$TotalInstallerCount = ($InstallerFiles | Measure-Object).Count
$ProtectedSqlCount = ($ProtectedSql | Measure-Object).Count
$RegisteredCount = ($InstallerFiles | Where-Object { $_.Registered -eq $true } | Measure-Object).Count
$OrphanCount = ($OrphanCandidates | Measure-Object).Count

$ProtectedSqlGB = [math]::Round((($ProtectedSql | Measure-Object Length -Sum).Sum) / 1GB, 2)
$RegisteredGB = [math]::Round(((($InstallerFiles | Where-Object { $_.Registered -eq $true }) | Measure-Object Length -Sum).Sum) / 1GB, 2)
$OrphanGB = [math]::Round((($OrphanCandidates | Measure-Object Length -Sum).Sum) / 1GB, 2)

Write-Log "Installer .MSI/.MSP files older than $MinimumAgeDays days found: $TotalInstallerCount"
Write-Log "Registered files protected: $RegisteredCount files / $RegisteredGB GB"
Write-Log "SQL-associated files protected: $ProtectedSqlCount files / $ProtectedSqlGB GB"
Write-Log "Delete-eligible non-SQL orphan files found: $OrphanCount files / $OrphanGB GB"

Write-Log ""
Write-Log "Largest delete-eligible non-SQL orphan files:"
if ($OrphanCandidates.Count -gt 0) {
    foreach ($Item in ($OrphanCandidates | Select-Object -First 25)) {
        Write-Log "$($Item.SizeGB) GB`t$($Item.LastWrite)`t$($Item.FullName)"
    }
}
else {
    Write-Log "No delete-eligible non-SQL orphan files found."
}

Write-Log ""
Write-Log "Largest SQL-protected files:"
if ($ProtectedSql.Count -gt 0) {
    foreach ($Item in ($ProtectedSql | Select-Object -First 25)) {
        Write-Log "PROTECTED SQL`t$($Item.SizeGB) GB`t$($Item.LastWrite)`t$($Item.FullName)`tReason: $($Item.SqlProtectionNote)"
    }
}
else {
    Write-Log "No SQL-associated installer cache files found."
}

$Deleted = New-Object System.Collections.Generic.List[object]
$Failed = New-Object System.Collections.Generic.List[object]

if ($DeleteOrphans -eq $true -and $OrphanCandidates.Count -gt 0) {
    Write-Log ""
    Write-Log "Delete mode selected. Deleting only non-registered, non-SQL orphaned installer files..."

    foreach ($Item in $OrphanCandidates) {
        try {
            # Final safety re-check immediately before delete
            $StillExists = Test-Path -LiteralPath $Item.FullName
            $StillSql = Test-IsSqlAssociated -FullName $Item.FullName -Name $Item.Name
            $StillRegistered = $RegisteredNormalized.Contains($Item.Normalized)

            if (-not $StillExists) {
                Write-Log "Skipped missing file: $($Item.FullName)" "WARN"
                continue
            }

            if ($StillSql -eq $true) {
                Write-Log "Skipped SQL-associated file during final check: $($Item.FullName)" "WARN"
                continue
            }

            if ($StillRegistered -eq $true) {
                Write-Log "Skipped registered file during final check: $($Item.FullName)" "WARN"
                continue
            }

            Remove-Item -LiteralPath $Item.FullName -Force -ErrorAction Stop

            $Deleted.Add([PSCustomObject]@{
                Name       = $Item.Name
                FullName   = $Item.FullName
                SizeGB     = $Item.SizeGB
                SizeMB     = $Item.SizeMB
                LastWrite  = $Item.LastWrite
                Result     = "Deleted"
            })

            Write-Log "Deleted: $($Item.FullName)"
        }
        catch {
            $Failed.Add([PSCustomObject]@{
                Name       = $Item.Name
                FullName   = $Item.FullName
                SizeGB     = $Item.SizeGB
                SizeMB     = $Item.SizeMB
                LastWrite  = $Item.LastWrite
                Result     = "Failed"
                Error      = $_.Exception.Message
            })

            Write-Log "Failed to delete $($Item.FullName): $($_.Exception.Message)" "WARN"
        }
    }
}
elseif ($DeleteOrphans -eq $false) {
    Write-Log "Delete mode disabled. No files deleted."
}
else {
    Write-Log "No delete-eligible files found. No files deleted."
}

$Deleted |
    Export-Csv -Path $DeletedCsv -NoTypeInformation -Force

$FailedCsv = Join-Path $Out "Failed_Deletions.csv"
$Failed |
    Export-Csv -Path $FailedCsv -NoTypeInformation -Force

$DeletedCount = ($Deleted | Measure-Object).Count
$FailedCount = ($Failed | Measure-Object).Count
$DeletedGB = [math]::Round((($Deleted | Measure-Object SizeGB -Sum).Sum), 2)

$FreeAfter = Get-DriveFreeGB
$InstallerSizeAfter = Get-FolderSizeGB -Path $InstallerPath

Write-Log ""
Write-Log "===== Cleanup Summary ====="
Write-Log "Deleted files: $DeletedCount"
Write-Log "Failed deletions: $FailedCount"
Write-Log "Approx deleted space: $DeletedGB GB"
Write-Log "Free space before: $FreeBefore GB"
Write-Log "Free space after: $FreeAfter GB"
Write-Log "Installer folder size before: $InstallerSizeBefore GB"
Write-Log "Installer folder size after: $InstallerSizeAfter GB"

Write-Log ""
Write-Log "===== Output Files ====="
Write-Log "Log: $Log"
Write-Log "All installer files CSV: $AllInstallerCsv"
Write-Log "Registered references CSV: $RegisteredRefsCsv"
Write-Log "SQL protected CSV: $ProtectedSqlCsv"
Write-Log "Orphan candidates CSV: $OrphanCandidatesCsv"
Write-Log "Deleted CSV: $DeletedCsv"
Write-Log "Skipped CSV: $SkippedCsv"
Write-Log "Failed deletions CSV: $FailedCsv"

$Readme = Join-Path $Out "README_SQLSAFE_INSTALLER_CLEANUP.txt"

@"
Windows Installer Orphan Cleanup SQLSAFE

This cleanup only deletes files from:
C:\Windows\Installer

Targeted file types:
.msi
.msp

Deletion rules:
1. File must be older than $MinimumAgeDays days.
2. File must NOT be referenced by Windows Installer registry data.
3. File must NOT appear SQL-associated by name or path.
4. File must pass a final safety check immediately before deletion.

Protected SQL-related terms include:
SQL
MSSQL
SQLServer
SQL Server
SQLEXPR
SQLEXPRADV
Microsoft SQL Server
FullText
Full Text
FTS
(add any custom application-specific keywords you configured above)
Setup Bootstrap
SQLSetup
SQLWriter
SQLBrowser
ReportServer

Review these files:
- Protected_SQL_DoNotDelete.csv
- Orphan_Candidates_NonSQL.csv
- Deleted_Orphans_NonSQL.csv
- Skipped_Protected_Or_Registered.csv

No SQL-associated files should have been deleted by this script.
"@ | Out-File -Path $Readme -Force

try {
    Compress-Archive -Path "$Out\*" -DestinationPath $ZipPath -Force
    Write-Log "Created zip: $ZipPath"
}
catch {
    Write-Log "Failed to create zip: $($_.Exception.Message)" "WARN"
}

Write-Log "===== Windows Installer Orphan Cleanup SQLSAFE Completed ====="
Write-Log "Zip: $ZipPath"

Write-Host ""
Write-Host "SQL-safe installer orphan cleanup complete." -ForegroundColor Green
Write-Host "Deleted files: $DeletedCount" -ForegroundColor Yellow
Write-Host "Approx deleted space: $DeletedGB GB" -ForegroundColor Yellow
Write-Host "SQL-protected files skipped: $ProtectedSqlCount" -ForegroundColor Yellow
Write-Host "Output zip:" -ForegroundColor Cyan
Write-Host $ZipPath -ForegroundColor Cyan