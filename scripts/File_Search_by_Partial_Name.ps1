<#
============================================
 Fast File Search by Partial Name
============================================
Searches a drive/folder recursively for files whose name contains
a given substring. Skips known slow/noisy system folders by default.

Examples:
    .\File_Search_by_Partial_Name.ps1
    .\File_Search_by_Partial_Name.ps1 -SearchTerm "invoice" -Path "D:\Data"
    .\File_Search_by_Partial_Name.ps1 -SearchTerm "log" -ExportCsv C:\Temp\results.csv
#>

param(
    [string]$SearchTerm,
    [string]$Path = "C:\",
    [string]$ExportCsv,
    [switch]$IncludeSystemFolders
)

if (-not $SearchTerm) {
    $SearchTerm = Read-Host "Enter part of the file name"
}

$excludeFolders = @(
    "\Windows\WinSxS",
    "\Windows\Temp",
    "\`$Recycle.Bin",
    "\System Volume Information",
    "\ProgramData\Microsoft\Windows Defender",
    "\Windows\CSC"
)

Write-Host "Searching '$Path' for files containing '$SearchTerm' ..."
Write-Host "This may take a while on large drives.`n"

$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

$results = Get-ChildItem -Path $Path -Filter "*$SearchTerm*" -Recurse -File -ErrorAction SilentlyContinue -Force |
    Where-Object {
        $filePath = $_.FullName
        $IncludeSystemFolders -or -not ($excludeFolders | Where-Object { $filePath -like "*$_*" })
    } |
    Select-Object FullName, @{Name="Size(MB)";Expression={[math]::Round($_.Length / 1MB, 3)}}, LastWriteTime |
    Sort-Object FullName

$stopwatch.Stop()

Write-Host "`n----------------------------------------"
Write-Host "Search complete in $([math]::Round($stopwatch.Elapsed.TotalSeconds, 1)) seconds."
Write-Host "Files found: $($results.Count)"
Write-Host "----------------------------------------`n"

$results | Format-Table -AutoSize

if ($ExportCsv) {
    try {
        $results | Export-Csv -Path $ExportCsv -NoTypeInformation -Force
        Write-Host "Results exported to: $ExportCsv" -ForegroundColor Cyan
    } catch {
        Write-Host "Failed to export CSV: $($_.Exception.Message)" -ForegroundColor Red
    }
}
