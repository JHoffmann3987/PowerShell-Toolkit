
$cv = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion"

[PSCustomObject]@{
    ProductName    = $cv.ProductName
    DisplayVersion = $cv.DisplayVersion
    CurrentBuild   = $cv.CurrentBuild
    UBR            = $cv.UBR
    DetectedOS     = if ($cv.CurrentBuild -ge 22000) { "Windows 11" } else { "Windows 10" }
}




# Example output:
# ProductName    : Windows 10 Pro
# DisplayVersion : 25H2
# CurrentBuild   : 26200
# UBR            : 8655
# DetectedOS     : Windows 11








