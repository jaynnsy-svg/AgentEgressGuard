$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$V = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
$prof = Join-Path $V 'profiles\R0c1XNGTqHbQ.yaml'
$bak = (Get-ChildItem ($prof + '.bak-*') | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName

Write-Host '=== restore from backup ==='
Write-Host ('  ' + $bak)
Copy-Item $bak $prof -Force

Write-Host ''
Write-Host '=== show proxy-groups tail and rules start ==='
$lines = [IO.File]::ReadAllLines($prof, [Text.Encoding]::UTF8)
for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '^proxy-groups:' -or $lines[$i] -match '^rules:') {
        Write-Host ('  --- line ' + ($i + 1) + ': ' + $lines[$i])
    }
}
$rulesIdx = -1
for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^rules:') { $rulesIdx = $i; break } }
Write-Host ('  rules: at line ' + ($rulesIdx + 1))
Write-Host '  --- context before rules: ---'
for ($i = [Math]::Max(0, $rulesIdx - 12); $i -lt $rulesIdx; $i++) { Write-Host ('  ' + ($i + 1) + ': ' + $lines[$i]) }
