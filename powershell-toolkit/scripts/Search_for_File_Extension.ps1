<#
============================================
 Search Drive for Files by Extension
============================================
Searches a drive/folder recursively for files matching a given
extension (default: .bak). Skips known slow/noisy system folders
by default.

Examples:
    .\Search_for_File_Extension.ps1
    .\Search_for_File_Extension.ps1 -Extension log -Path "D:\Logs"
    .\Search_for_File_Extension.ps1 -Extension bak -ExportCsv C:\Temp\bak_files.csv
#>

param(
    [string]$Extension = "bak",
    [string]$Path = "C:\",
    [string]$ExportCsv,
    [switch]$IncludeSystemFolders
)

if (-not $Extension.StartsWith(".")) {
    $Extension = ".$Extension"
}

$excludeFolders = @(
    "\Windows\WinSxS",
    "\Windows\Temp",
    "\`$Recycle.Bin",
    "\System Volume Information",
    "\ProgramData\Microsoft\Windows Defender",
    "\Windows\CSC"
)

Write-Host "Searching '$Path' for *$Extension files ..."
Write-Host "This may take several minutes.`n"

$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

$results = Get-ChildItem -Path $Path -Filter "*$Extension" -Recurse -File -ErrorAction SilentlyContinue -Force |
    Where-Object {
        $filePath = $_.FullName
        $IncludeSystemFolders -or -not ($excludeFolders | Where-Object { $filePath -like "*$_*" })
    } |
    Select-Object FullName, @{Name="Size(MB)";Expression={[math]::Round($_.Length / 1MB, 2)}}, LastWriteTime |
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
