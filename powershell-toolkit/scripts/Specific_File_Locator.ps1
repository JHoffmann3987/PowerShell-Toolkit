<#
============================================
 Specific File Locator
============================================
Searches a drive/folder for an exact file name and displays the
full path of any matches. Uses -Include (not -Filter) so file
names containing spaces or special characters match reliably.

Examples:
    .\Specific_File_Locator.ps1
    .\Specific_File_Locator.ps1 -FileName "SKILL 4.md"
    .\Specific_File_Locator.ps1 -FileName "config.ini" -Path "D:\Apps" -ExportCsv C:\Temp\found.csv
#>

param(
    [string]$FileName,
    [string]$Path = "C:\",
    [string]$ExportCsv,
    [switch]$IncludeSystemFolders
)

if (-not $FileName) {
    $FileName = Read-Host "Enter the exact file name to search for (e.g. SKILL 4.md)"
}

$excludeFolders = @(
    "\Windows\WinSxS",
    "\Windows\Temp",
    "\`$Recycle.Bin",
    "\System Volume Information",
    "\ProgramData\Microsoft\Windows Defender",
    "\Windows\CSC"
)

Write-Host "Searching '$Path' for exact file name '$FileName' ..."
Write-Host "This may take a while on large drives.`n"

$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
$deniedCount = 0

$results = Get-ChildItem -Path $Path -Include $FileName -Recurse -File -Force -ErrorAction SilentlyContinue -ErrorVariable errs |
    Where-Object {
        $filePath = $_.FullName
        $IncludeSystemFolders -or -not ($excludeFolders | Where-Object { $filePath -like "*$_*" })
    }

$deniedCount = ($errs | Where-Object { $_.CategoryInfo.Category -eq "PermissionDenied" }).Count

foreach ($file in $results) {
    Write-Host "Found: $($file.FullName)" -ForegroundColor Green
}

$stopwatch.Stop()

Write-Host "`n----------------------------------------"
Write-Host "Search complete in $([math]::Round($stopwatch.Elapsed.TotalSeconds, 1)) seconds."
Write-Host "Matches found: $($results.Count)"
if ($deniedCount -gt 0) {
    Write-Host "Access denied on $deniedCount folder(s) during search." -ForegroundColor Yellow
}
Write-Host "----------------------------------------`n"

if ($ExportCsv -and $results.Count -gt 0) {
    try {
        $results | Select-Object FullName, Length, LastWriteTime |
            Export-Csv -Path $ExportCsv -NoTypeInformation -Force
        Write-Host "Results exported to: $ExportCsv" -ForegroundColor Cyan
    } catch {
        Write-Host "Failed to export CSV: $($_.Exception.Message)" -ForegroundColor Red
    }
}
