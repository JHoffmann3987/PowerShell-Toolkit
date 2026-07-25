Get-ChildItem C:\Users -Directory | Select-Object Name,
@{Name="SizeGB";Expression={
    "{0:N2}" -f ((Get-ChildItem $_.FullName -Recurse -ErrorAction SilentlyContinue | 
    Measure-Object Length -Sum).Sum / 1GB)
}} | Sort-Object SizeGB -Descending