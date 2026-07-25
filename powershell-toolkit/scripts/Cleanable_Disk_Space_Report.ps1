# ==========================================
# Cleanable Disk Space Report
# Reports space that can potentially be freed
# ==========================================

function Get-FolderSize {
    param ($Path)

    if (Test-Path $Path) {
        try {
            (Get-ChildItem $Path -Recurse -Force -ErrorAction SilentlyContinue |
                Measure-Object -Property Length -Sum).Sum
        }
        catch {
            0
        }
    }
    else {
        0
    }
}

$Locations = @(
    @{ Name = "Windows Temp"; Path = "$env:windir\Temp" }
    @{ Name = "User Temp"; Path = $env:TEMP }
    @{ Name = "Recycle Bin"; Path = "C:\$Recycle.Bin" }
    @{ Name = "Software Distribution Download Cache"; Path = "C:\Windows\SoftwareDistribution\Download" }
    @{ Name = "Windows Error Reports"; Path = "C:\ProgramData\Microsoft\Windows\WER" }
    @{ Name = "Chrome Cache"; Path = "$env:LOCALAPPDATA\Google\Chrome\User Data\Default\Cache" }
    @{ Name = "Edge Cache"; Path = "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default\Cache" }
)

$Results = foreach ($Location in $Locations) {
    $Size = Get-FolderSize $Location.Path

    [PSCustomObject]@{
        Location = $Location.Name
        Path     = $Location.Path
        SizeGB   = "{0:N2}" -f ($Size / 1GB)
    }
}

Write-Host "`n===== POTENTIALLY CLEANABLE SPACE =====`n" -ForegroundColor Cyan
$Results | Sort-Object {[double]$_.SizeGB} -Descending | Format-Table -AutoSize

$TotalBytes = ($Locations | ForEach-Object {
    Get-FolderSize $_.Path
} | Measure-Object -Sum).Sum

Write-Host ""
Write-Host ("Total Potential Cleanup Space: {0:N2} GB" -f ($TotalBytes / 1GB)) -ForegroundColor Green