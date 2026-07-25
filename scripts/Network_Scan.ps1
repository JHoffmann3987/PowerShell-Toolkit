<#
.SYNOPSIS
    Multi-threaded network scanner: discovers live hosts, resolves hostnames,
    checks open ports, and looks up NIC manufacturer via MAC/OUI.

.DESCRIPTION
    - Pings every host in the given subnet in parallel (runspace pool)
    - Resolves hostname via DNS
    - Checks a configurable list of TCP ports
    - Grabs MAC address from the local ARP table (only works for hosts on
      the same L2 segment as the machine running the script) and resolves
      the manufacturer from the OUI (first 3 octets), first from a local
      cache and falling back to the api.macvendors.com API if online.
    - Outputs to console, and optionally exports to CSV.

.PARAMETER Subnet
    First three octets of the subnet, e.g. "10.1.11" (scans .1 to .254).
    Optional — if omitted, the script auto-detects the local subnet from
    the machine's active network adapters (preferring 192.168.x, then
    10.x, then 172.16-31.x private ranges).

.PARAMETER Ports
    Array of TCP ports to check on each live host.

.PARAMETER MaxThreads
    Number of concurrent runspaces.

.PARAMETER ExportPath
    Optional path to export results as CSV.

.EXAMPLE
    .\Network_Scan.ps1 -Subnet "10.1.11" -Ports 22,80,443,445,3389 -ExportPath "C:\Temp\scan.csv"
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [ValidatePattern('^\d{1,3}\.\d{1,3}\.\d{1,3}$')]
    [string]$Subnet,

    [Parameter(Mandatory = $false)]
    [int[]]$Ports = @(22, 80, 443, 445, 3389),

    [Parameter(Mandatory = $false)]
    [int]$MaxThreads = 50,

    [Parameter(Mandatory = $false)]
    [int]$PingTimeoutMs = 500,

    [Parameter(Mandatory = $false)]
    [int]$PortTimeoutMs = 300,

    [Parameter(Mandatory = $false)]
    [string]$ExportPath,

    [Parameter(Mandatory = $false)]
    [switch]$NoManufacturerLookup
)

$ErrorActionPreference = "Stop"

# ----------------------------------------------------------------------
# Auto-detect the local subnet if -Subnet wasn't supplied.
# Looks at active IPv4 interfaces, skips loopback/APIPA/virtual adapters,
# and prefers private (RFC1918) ranges: 10.x, 172.16-31.x, 192.168.x
# ----------------------------------------------------------------------

function Get-LocalSubnet {
    $Candidates = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object {
            $_.IPAddress -notlike "127.*" -and
            $_.IPAddress -notlike "169.254.*" -and
            $_.PrefixOrigin -ne 'WellKnown'
        }

    # Prefer adapters that are actually "Up" and not virtual/loopback in name
    $Candidates = $Candidates | Where-Object {
        $Adapter = Get-NetAdapter -InterfaceIndex $_.InterfaceIndex -ErrorAction SilentlyContinue
        $Adapter -and $Adapter.Status -eq 'Up' -and
        $Adapter.InterfaceDescription -notmatch 'Virtual|Loopback|VPN'
    }

    # Rank by private range preference: 192.168 > 10 > 172.16-31 > anything else
    $Ranked = $Candidates | Sort-Object {
        switch -Regex ($_.IPAddress) {
            '^192\.168\.'                  { 0; break }
            '^10\.'                        { 1; break }
            '^172\.(1[6-9]|2\d|3[0-1])\.'  { 2; break }
            default                        { 3 }
        }
    }

    $Best = $Ranked | Select-Object -First 1

    if (-not $Best) {
        throw "Could not auto-detect a local IPv4 subnet. Please specify -Subnet manually (e.g. -Subnet '10.1.11')."
    }

    $Octets = $Best.IPAddress.Split('.')
    return "$($Octets[0]).$($Octets[1]).$($Octets[2])"
}

if (-not $Subnet) {
    $Subnet = Get-LocalSubnet
    Write-Host "No -Subnet specified, auto-detected: $Subnet.0/24" -ForegroundColor Yellow
}

# ----------------------------------------------------------------------
# Refresh ARP table first so MAC lookups have something to find.
# A quick ping sweep alone won't always populate ARP entries in time,
# so we do a lightweight arp -a refresh after the scan too.
# ----------------------------------------------------------------------

$RunspacePool = [runspacefactory]::CreateRunspacePool(1, $MaxThreads)
$RunspacePool.Open()

$ScriptBlock = {
    param($IP, $Ports, $PingTimeoutMs, $PortTimeoutMs)

    $Ping = New-Object System.Net.NetworkInformation.Ping
    try {
        $Reply = $Ping.Send($IP, $PingTimeoutMs)
    }
    catch {
        $Reply = $null
    }

    if (-not $Reply -or $Reply.Status -ne 'Success') {
        return
    }

    # Hostname resolution
    try {
        $Hostname = [System.Net.Dns]::GetHostEntry($IP).HostName
    }
    catch {
        $Hostname = "Unknown"
    }

    # Port scan (raw TCP, faster/more reliable than Test-NetConnection in a loop)
    $OpenPorts = @()
    foreach ($Port in $Ports) {
        $Client = New-Object System.Net.Sockets.TcpClient
        try {
            $Async = $Client.BeginConnect($IP, $Port, $null, $null)
            $Success = $Async.AsyncWaitHandle.WaitOne($PortTimeoutMs)
            if ($Success -and $Client.Connected) {
                $OpenPorts += $Port
            }
        }
        catch { }
        finally {
            $Client.Close()
        }
    }

    [PSCustomObject]@{
        IP        = $IP
        Hostname  = $Hostname
        OpenPorts = ($OpenPorts -join ',')
        MAC       = $null   # filled in after the scan, via the ARP table
    }
}

$Jobs = @()

1..254 | ForEach-Object {
    $IP = "$Subnet.$_"
    $PowerShell = [powershell]::Create()
    $PowerShell.RunspacePool = $RunspacePool

    $null = $PowerShell.AddScript($ScriptBlock).
        AddArgument($IP).
        AddArgument($Ports).
        AddArgument($PingTimeoutMs).
        AddArgument($PortTimeoutMs)

    $Jobs += [PSCustomObject]@{
        Pipe   = $PowerShell
        Handle = $PowerShell.BeginInvoke()
        IP     = $IP
    }
}

Write-Host "Scanning $Subnet.1-254 across $MaxThreads threads..." -ForegroundColor Cyan

$Total = $Jobs.Count
$Completed = 0
$Results = @()

foreach ($Job in $Jobs) {
    $Completed++
    Write-Progress -Activity "Scanning $Subnet.0/24" -Status "$Completed / $Total" -PercentComplete (($Completed / $Total) * 100)

    $JobResult = $Job.Pipe.EndInvoke($Job.Handle)
    if ($JobResult) {
        $Results += $JobResult
    }
    $Job.Pipe.Dispose()
}

Write-Progress -Activity "Scanning $Subnet.0/24" -Completed

$RunspacePool.Close()
$RunspacePool.Dispose()

# ----------------------------------------------------------------------
# MAC / Manufacturer lookup
# arp -a only has entries for hosts the local machine has actually
# talked to (which the ping sweep above just did), and only for hosts
# on the same broadcast domain / VLAN as this machine.
# ----------------------------------------------------------------------

function Get-ArpTable {
    $ArpOutput = arp -a
    $Table = @{}
    foreach ($Line in $ArpOutput) {
        if ($Line -match '(\d{1,3}(?:\.\d{1,3}){3})\s+([0-9a-fA-F-]{17})') {
            $Table[$Matches[1]] = ($Matches[2] -replace '-', ':').ToUpper()
        }
    }
    return $Table
}

$ArpTable = Get-ArpTable

# Small local cache so repeated OUIs in one scan only hit the API once
$OuiCache = @{}

function Get-Manufacturer {
    param([string]$MacAddress)

    if (-not $MacAddress) { return "Unknown" }

    $Oui = ($MacAddress -replace ':', '').Substring(0, 6).ToUpper()

    if ($OuiCache.ContainsKey($Oui)) {
        return $OuiCache[$Oui]
    }

    try {
        $Vendor = Invoke-RestMethod -Uri "https://api.macvendors.com/$MacAddress" -TimeoutSec 3 -ErrorAction Stop
        $OuiCache[$Oui] = $Vendor
        return $Vendor
    }
    catch {
        $OuiCache[$Oui] = "Unknown"
        return "Unknown"
    }
}

foreach ($Result in $Results) {
    if ($ArpTable.ContainsKey($Result.IP)) {
        $Result.MAC = $ArpTable[$Result.IP]
    }
}

if (-not $NoManufacturerLookup) {
    $Results | Add-Member -NotePropertyName Manufacturer -NotePropertyValue "Unknown" -Force
    foreach ($Result in $Results) {
        if ($Result.MAC) {
            # Small delay to be polite to the free API and avoid rate limiting
            Start-Sleep -Milliseconds 150
            $Result.Manufacturer = Get-Manufacturer -MacAddress $Result.MAC
        }
    }
}
else {
    $Results | Add-Member -NotePropertyName Manufacturer -NotePropertyValue "N/A" -Force
}

# ----------------------------------------------------------------------
# Output
# ----------------------------------------------------------------------

Write-Host ""
Write-Host "Found $($Results.Count) live host(s) on $Subnet.0/24" -ForegroundColor Green
Write-Host ""

$Results |
    Sort-Object { [version]($_.IP) } |
    Format-Table IP, Hostname, OpenPorts, MAC, Manufacturer -AutoSize -Wrap

if ($ExportPath) {
    $Results | Sort-Object { [version]($_.IP) } | Export-Csv -Path $ExportPath -NoTypeInformation
    Write-Host "Results exported to $ExportPath" -ForegroundColor Yellow
}
