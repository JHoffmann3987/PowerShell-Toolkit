<#
.SYNOPSIS
    MSP PC Inventory - Comprehensive system information report
.DESCRIPTION
    Collects hardware, OS, network, security, and process data.
    Exports a JSON snapshot to $env:TEMP on completion.
.PARAMETER ExportPath
    Override the default JSON export location.
.PARAMETER NoExport
    Skip JSON export.
#>

param(
    [string]$ExportPath = "$env:TEMP\PCInventory_$($env:COMPUTERNAME)_$(Get-Date -Format 'yyyyMMdd_HHmm').json",
    [switch]$NoExport
)

$sw = [System.Diagnostics.Stopwatch]::StartNew()

# ── Helpers ───────────────────────────────────────────────────────────────────

function Write-Section {
    param([string]$Title)
    Write-Host ""
    Write-Host "━━━  $Title  ━━━" -ForegroundColor Cyan
    Write-Host ""
}

function Write-Field {
    param([string]$Label, [string]$Value, [System.ConsoleColor]$Color = [System.ConsoleColor]::White)
    Write-Host ("  {0,-18} {1}" -f "${Label}:", $Value) -ForegroundColor $Color
}

function Show-Bar {
    param([double]$Value, [double]$Max, [int]$Width = 24)
    if ($Max -le 0) { return "[" + ("░" * $Width) + "]" }
    $filled = [math]::Max(1, [math]::Min([math]::Round(($Value / $Max) * $Width), $Width))
    return "[" + ("█" * $filled) + ("░" * ($Width - $filled)) + "]"
}

function Safe-CimQuery {
    param([string]$ClassName, [string]$Namespace = "root/cimv2", [string]$Filter = "")
    try {
        $params = @{ ClassName = $ClassName; Namespace = $Namespace; ErrorAction = "Stop" }
        if ($Filter) { $params.Filter = $Filter }
        return Get-CimInstance @params
    } catch {
        return $null
    }
}

# ── Collect all CIM data upfront (single pass) ────────────────────────────────

$Computer   = Safe-CimQuery "Win32_ComputerSystem"
$OS         = Safe-CimQuery "Win32_OperatingSystem"
$BIOS       = Safe-CimQuery "Win32_BIOS"
$CPUs       = Safe-CimQuery "Win32_Processor"
$MemSlots   = Safe-CimQuery "Win32_PhysicalMemory"
$Disks      = Safe-CimQuery "Win32_LogicalDisk" -Filter "DriveType=3"
$AVProducts = Safe-CimQuery "AntivirusProduct" -Namespace "root/SecurityCenter2"

# ── Header ────────────────────────────────────────────────────────────────────

Clear-Host
Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║            MSP PC INVENTORY                          ║" -ForegroundColor Cyan
Write-Host "╚══════════════════════════════════════════════════════╝" -ForegroundColor Cyan

# ── Computer ──────────────────────────────────────────────────────────────────

Write-Section "COMPUTER"
if ($Computer) {
    Write-Field "Hostname"     $env:COMPUTERNAME           Cyan
    Write-Field "Manufacturer" $Computer.Manufacturer
    Write-Field "Model"        $Computer.Model
    $serial = if ($BIOS.SerialNumber) { $BIOS.SerialNumber } else { "N/A" }
    Write-Field "Serial"       $serial
    Write-Field "Domain"       $Computer.Domain
    Write-Field "Logged In"    $env:USERNAME
} else {
    Write-Host "  (Win32_ComputerSystem unavailable)" -ForegroundColor DarkGray
}

# ── Operating System ──────────────────────────────────────────────────────────

Write-Section "OPERATING SYSTEM"
if ($OS) {
    $Uptime   = (Get-Date) - $OS.LastBootUpTime
    $UptimeStr = "$($Uptime.Days)d $($Uptime.Hours)h $($Uptime.Minutes)m"

    # Color uptime: green < 7d, yellow 7-30d, red > 30d
    $uptimeColor = if ($Uptime.Days -gt 30) { "Red" } elseif ($Uptime.Days -gt 7) { "Yellow" } else { "Green" }

    Write-Field "OS"           $OS.Caption
    Write-Field "Version"      $OS.Version
    Write-Field "Build"        $OS.BuildNumber
    Write-Field "Install Date" $OS.InstallDate.ToString("yyyy-MM-dd")
    Write-Field "Last Boot"    $OS.LastBootUpTime.ToString("yyyy-MM-dd HH:mm")
    Write-Field "Uptime"       $UptimeStr $uptimeColor

    $freeRAM  = [math]::Round($OS.FreePhysicalMemory / 1MB, 1)
    $totalRAM = [math]::Round($Computer.TotalPhysicalMemory / 1GB, 1)
    $usedRAM  = [math]::Round($totalRAM - ($OS.FreePhysicalMemory / 1GB), 1)
    Write-Field "RAM In Use"   "$usedRAM GB / $totalRAM GB  $(Show-Bar $usedRAM $totalRAM)"
} else {
    Write-Host "  (Win32_OperatingSystem unavailable)" -ForegroundColor DarkGray
}

# ── Processor ─────────────────────────────────────────────────────────────────

Write-Section "PROCESSOR"
if ($CPUs) {
    foreach ($CPU in $CPUs) {
        Write-Field "CPU"     $CPU.Name
        Write-Field "Cores"   "$($CPU.NumberOfCores) physical / $($CPU.NumberOfLogicalProcessors) logical"

        $load = $CPU.LoadPercentage
        $loadColor = if ($load -gt 85) { "Red" } elseif ($load -gt 60) { "Yellow" } else { "Green" }
        Write-Field "Load" "$load%  $(Show-Bar $load 100 20)" $loadColor
    }
} else {
    Write-Host "  (Win32_Processor unavailable)" -ForegroundColor DarkGray
}

# ── Memory Slots ──────────────────────────────────────────────────────────────

Write-Section "MEMORY SLOTS"
if ($MemSlots) {
    $slotNum = 1
    foreach ($stick in $MemSlots) {
        $sizeGB = [math]::Round($stick.Capacity / 1GB, 0)
        $speed  = if ($stick.Speed) { "$($stick.Speed) MHz" } else { "unknown speed" }
        $type   = switch ($stick.MemoryType) {
            20 {"DDR"} 21 {"DDR2"} 24 {"DDR3"} 26 {"DDR4"} 34 {"DDR5"} default {"Unknown"}
        }
        Write-Field "Slot $slotNum" "$sizeGB GB  $type  $speed  [$($stick.BankLabel)]"
        $slotNum++
    }
} else {
    Write-Host "  (Win32_PhysicalMemory unavailable)" -ForegroundColor DarkGray
}

# ── Disks ─────────────────────────────────────────────────────────────────────

Write-Section "DISKS"
if ($Disks) {
    foreach ($disk in $Disks) {
        $total   = [math]::Round($disk.Size / 1GB, 1)
        $free    = [math]::Round($disk.FreeSpace / 1GB, 1)
        $used    = [math]::Round($total - $free, 1)
        $pct     = if ($total -gt 0) { [math]::Round(($used / $total) * 100, 0) } else { 0 }
        $barColor = if ($pct -gt 90) { "Red" } elseif ($pct -gt 75) { "Yellow" } else { "Green" }
        $bar      = Show-Bar $used $total

        Write-Host ("  {0}  Used {1,6} GB  Free {2,6} GB  Total {3,6} GB  {4}%  " -f `
            $disk.DeviceID, $used, $free, $total, $pct) -NoNewline
        Write-Host $bar -ForegroundColor $barColor
    }
} else {
    Write-Host "  (No fixed disks found)" -ForegroundColor DarkGray
}

# ── Network Adapters ──────────────────────────────────────────────────────────

Write-Section "NETWORK ADAPTERS"
try {
    $adapters = Get-NetAdapter -ErrorAction Stop |
                Select-Object Name, Status, MacAddress, LinkSpeed
    if ($adapters) {
        foreach ($a in $adapters) {
            $statusColor = if ($a.Status -eq "Up") { "Green" } else { "DarkGray" }
            Write-Host ("  {0,-35} {1,-8} {2,-20} {3}" -f `
                $a.Name, $a.Status, $a.MacAddress, $a.LinkSpeed) -ForegroundColor $statusColor
        }
    }
} catch {
    Write-Host "  (Get-NetAdapter failed: $($_.Exception.Message))" -ForegroundColor DarkGray
}

# ── IP Addresses ──────────────────────────────────────────────────────────────

Write-Section "IP ADDRESSES"
try {
    $ips = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop |
           Where-Object { $_.IPAddress -notlike "127.*" -and $_.IPAddress -notlike "169.254.*" } |
           Select-Object InterfaceAlias, IPAddress, PrefixLength
    if ($ips) {
        foreach ($ip in $ips) {
            Write-Field $ip.InterfaceAlias "$($ip.IPAddress)/$($ip.PrefixLength)"
        }
    } else {
        Write-Host "  (No non-loopback IPv4 addresses found)" -ForegroundColor DarkGray
    }
} catch {
    Write-Host "  (Get-NetIPAddress failed: $($_.Exception.Message))" -ForegroundColor DarkGray
}

# ── Antivirus ─────────────────────────────────────────────────────────────────

Write-Section "ANTIVIRUS"
if ($AVProducts) {
    foreach ($av in $AVProducts) {
        # ProductState: hex decode — bits 12-19 = definition status, bits 4-11 = real-time status
        $state       = $av.ProductState
        $rtEnabled   = (($state -band 0x1000) -ne 0)
        $defsOld     = (($state -band 0x0010) -ne 0)
        $rtStr       = if ($rtEnabled) { "Real-time ON" } else { "Real-time OFF" }
        $defStr      = if ($defsOld)   { "Defs OUT OF DATE" } else { "Defs current" }
        $avColor     = if (-not $rtEnabled -or $defsOld) { "Red" } else { "Green" }

        Write-Host ("  {0,-40} {1,-15} {2}" -f $av.displayName, $rtStr, $defStr) -ForegroundColor $avColor
    }
} else {
    Write-Host "  None detected (or running as non-admin / server OS)" -ForegroundColor Yellow
}

# ── BitLocker ─────────────────────────────────────────────────────────────────

Write-Section "BITLOCKER"
try {
    $blVolumes = Get-BitLockerVolume -ErrorAction Stop
    if ($blVolumes) {
        foreach ($vol in $blVolumes) {
            $protColor = if ($vol.ProtectionStatus -eq "On") { "Green" } else { "Yellow" }
            Write-Host ("  {0,-6} {1,-25} Protection: {2}" -f `
                $vol.MountPoint, $vol.VolumeStatus, $vol.ProtectionStatus) -ForegroundColor $protColor
        }
    }
} catch [System.Management.Automation.CommandNotFoundException] {
    Write-Host "  BitLocker module not available on this OS edition" -ForegroundColor DarkGray
} catch {
    Write-Host "  BitLocker query failed: $($_.Exception.Message)" -ForegroundColor DarkGray
}

# ── Printers ──────────────────────────────────────────────────────────────────

Write-Section "INSTALLED PRINTERS"
try {
    $printers = Get-Printer -ErrorAction Stop
    if ($printers) {
        $printerData = $printers | ForEach-Object {
            $port = Get-PrinterPort -Name $_.PortName -ErrorAction SilentlyContinue
            [PSCustomObject]@{
                Printer = $_.Name
                IP      = if ($port.PrinterHostAddress) { $port.PrinterHostAddress } else { "-" }
                Driver  = $_.DriverName
                Port    = $_.PortName
                Default = if ($_.Default) { "Yes" } else { "" }
            }
        }
        $printerData | Format-Table -AutoSize | Out-String | Write-Host
    } else {
        Write-Host "  No printers installed" -ForegroundColor DarkGray
    }
} catch {
    Write-Host "  (Get-Printer failed: $($_.Exception.Message))" -ForegroundColor DarkGray
}

# ── Mapped Drives ─────────────────────────────────────────────────────────────

Write-Section "MAPPED DRIVES"
$mapped = Get-PSDrive -PSProvider FileSystem |
          Where-Object { $_.Root -like "\\*" }
if ($mapped) {
    $mapped | Select-Object Name, Root, @{n='DisplayRoot';e={$_.DisplayRoot}} |
        Format-Table -AutoSize | Out-String | Write-Host
} else {
    Write-Host "  No mapped drives" -ForegroundColor DarkGray
}

# ── Top Processes by Memory ───────────────────────────────────────────────────

Write-Section "TOP 10 PROCESSES BY MEMORY"
Get-Process -ErrorAction SilentlyContinue |
    Sort-Object WorkingSet64 -Descending |
    Select-Object -First 10 |
    ForEach-Object {
        $ramMB = [math]::Round($_.WorkingSet64 / 1MB, 1)
        $cpuS  = [math]::Round($_.CPU, 1)
        Write-Host ("  {0,-35} RAM: {1,8} MB   CPU: {2,8}s   PID: {3}" -f `
            $_.ProcessName, $ramMB, $cpuS, $_.Id)
    }

# ── Export ────────────────────────────────────────────────────────────────────

if (-not $NoExport) {
    Write-Section "EXPORT"

    $exportObj = [ordered]@{
        Collected   = (Get-Date).ToString("o")
        Hostname    = $env:COMPUTERNAME
        Manufacturer = $Computer.Manufacturer
        Model        = $Computer.Model
        Serial       = $BIOS.SerialNumber
        Domain       = $Computer.Domain
        OS           = $OS.Caption
        OSVersion    = $OS.Version
        OSBuild      = $OS.BuildNumber
        InstallDate  = $OS.InstallDate
        LastBoot     = $OS.LastBootUpTime
        UptimeDays   = [math]::Round(((Get-Date) - $OS.LastBootUpTime).TotalDays, 1)
        CPU          = ($CPUs | Select-Object -First 1).Name
        CPUCores     = ($CPUs | Select-Object -First 1).NumberOfCores
        CPUThreads   = ($CPUs | Select-Object -First 1).NumberOfLogicalProcessors
        CPULoad      = ($CPUs | Select-Object -First 1).LoadPercentage
        TotalRAM_GB  = [math]::Round($Computer.TotalPhysicalMemory / 1GB, 1)
        FreeRAM_GB   = [math]::Round($OS.FreePhysicalMemory / 1MB, 1)
        Disks        = ($Disks | ForEach-Object {
            [ordered]@{
                Drive    = $_.DeviceID
                Total_GB = [math]::Round($_.Size / 1GB, 1)
                Free_GB  = [math]::Round($_.FreeSpace / 1GB, 1)
            }
        })
        Antivirus    = ($AVProducts | ForEach-Object { $_.displayName })
        LoggedInUser = $env:USERNAME
    }

    try {
        $exportObj | ConvertTo-Json -Depth 4 | Out-File -FilePath $ExportPath -Encoding UTF8 -ErrorAction Stop
        Write-Host "  Saved: $ExportPath" -ForegroundColor Green
    } catch {
        Write-Host "  Export failed: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# ── Footer ────────────────────────────────────────────────────────────────────

$sw.Stop()
Write-Host ""
Write-Host "━━━  INVENTORY COMPLETE  ━━━" -ForegroundColor Green
Write-Host "  Completed in $($sw.Elapsed.ToString('mm\:ss\.ff'))" -ForegroundColor DarkGray
Write-Host ""
