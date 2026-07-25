# List Installed Applications

$Paths = @(
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
    "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
    "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
)

Get-ItemProperty $Paths |
Where-Object { $_.DisplayName } |
Select-Object `
    DisplayName,
    DisplayVersion,
    Publisher,
    InstallDate |
Sort-Object DisplayName |
Format-Table -AutoSize