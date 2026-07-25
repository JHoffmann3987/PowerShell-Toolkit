# Get-PendingUpdates.ps1
# Checks for pending Windows Updates on the local machine
# Designed for NinjaOne background script execution (SYSTEM context, non-interactive)

Write-Output "--- Pending Windows Updates ---"
Write-Output "Computer  : $env:COMPUTERNAME"
Write-Output "Timestamp : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Write-Output ""

try {
    # Create Windows Update searcher via COM
    $UpdateSession  = New-Object -ComObject Microsoft.Update.Session
    $UpdateSearcher = $UpdateSession.CreateUpdateSearcher()

    Write-Output "Searching for pending updates (this may take a moment)..."

    # IsInstalled=0 means not yet installed
    $SearchResult = $UpdateSearcher.Search("IsInstalled=0 and Type='Software'")
    $Updates      = $SearchResult.Updates

    if ($Updates.Count -eq 0) {
        Write-Output ""
        Write-Output "Result: No pending updates found. Machine is up to date."
    }
    else {
        Write-Output ""
        Write-Output "Pending update count: $($Updates.Count)"
        Write-Output ""

        $index = 1
        foreach ($Update in $Updates) {

            # Severity — may be empty for some updates
            $severity = if ($Update.MsrcSeverity) { $Update.MsrcSeverity } else { "N/A" }

            # KB article numbers
            $kbs = if ($Update.KBArticleIDs.Count -gt 0) {
                ($Update.KBArticleIDs | ForEach-Object { "KB$_" }) -join ", "
            } else { "N/A" }

            # Download size in MB
            $sizeMB = if ($Update.MaxDownloadSize -gt 0) {
                [math]::Round($Update.MaxDownloadSize / 1MB, 1)
            } else { "Unknown" }

            Write-Output "[$index] $($Update.Title)"
            Write-Output "     KB Articles : $kbs"
            Write-Output "     Severity    : $severity"
            Write-Output "     Size        : $sizeMB MB"
            Write-Output "     Reboot Req  : $($Update.RebootRequired)"
            Write-Output ""
            $index++
        }

        # Summary counts
        $criticalCount = ($Updates | Where-Object { $_.MsrcSeverity -eq "Critical" }).Count
        $importantCount = ($Updates | Where-Object { $_.MsrcSeverity -eq "Important" }).Count
        $rebootCount   = ($Updates | Where-Object { $_.RebootRequired -eq $true }).Count

        Write-Output "------------------------------"
        Write-Output "Summary:"
        Write-Output "  Total Pending  : $($Updates.Count)"
        Write-Output "  Critical       : $criticalCount"
        Write-Output "  Important      : $importantCount"
        Write-Output "  Require Reboot : $rebootCount"
        Write-Output "------------------------------"
    }
}
catch {
    Write-Output "ERROR: Failed to query Windows Update."
    Write-Output "Detail: $($_.Exception.Message)"
    Write-Output ""
    Write-Output "Common causes:"
    Write-Output "  - Windows Update service (wuauserv) is stopped or disabled"
    Write-Output "  - WSUS/SCCM policy blocking direct queries"
    Write-Output "  - Script not running with sufficient permissions"
    exit 1
}
