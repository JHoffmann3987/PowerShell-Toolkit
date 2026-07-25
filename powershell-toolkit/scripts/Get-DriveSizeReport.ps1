# Get-DriveSizeReport.ps1
# Reports top-level C:\ directory sizes in GB, sorted descending.
# Runs size calculations in parallel and skips protected system paths.

$skipFolders = @(
    'System Volume Information',
    '$Recycle.Bin',
    '$WinREAgent',
    'Recovery',
    'Config.Msi'
)

$dirs = Get-ChildItem C:\ -Directory -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -notin $skipFolders }

# Run size calculation in parallel using jobs
$jobs = foreach ($dir in $dirs) {
    Start-Job -ArgumentList $dir.FullName, $dir.Name -ScriptBlock {
        param($path, $name)
        $size = (Get-ChildItem $path -Recurse -Force -ErrorAction SilentlyContinue |
            Measure-Object Length -Sum).Sum
        [PSCustomObject]@{
            Name   = $name
            SizeGB = [math]::Round($size / 1GB, 2)
        }
    }
}

# Wait for all jobs and collect results
$results = $jobs | Wait-Job | Receive-Job
$jobs | Remove-Job

$results | Sort-Object SizeGB -Descending |
    Format-Table -AutoSize @{Label="Folder"; Expression={$_.Name}},
                            @{Label="Size (GB)"; Expression={ "{0:N2}" -f $_.SizeGB }}
