$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$V = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
$prof = Join-Path $V 'profiles\R0c1XNGTqHbQ.yaml'
$core = 'E:\工具\翻墙工具\Clash Verge\verge-mihomo.exe'

Copy-Item $prof ($prof + '.bak2') -Force
$lines = [System.Collections.Generic.List[string]]::new()
[IO.File]::ReadAllLines($prof, [Text.Encoding]::UTF8) | ForEach-Object { $lines.Add($_) }

# locate rules:
$rulesIdx = -1
for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^rules:') { $rulesIdx = $i; break } }
if ($rulesIdx -lt 0) { Write-Host '*** rules: not found ***'; exit 1 }
Write-Host ('rules: at line ' + ($rulesIdx + 1))

# 1) insert CN direct group right before rules:
if (($lines -join "`n") -notmatch 'name: CN 直连') {
    $grp = @(
        '  - name: CN 直连',
        '    type: select',
        '    proxies:',
        '      - DIRECT',
        ''
    )
    for ($k = $grp.Count - 1; $k -ge 0; $k--) { $lines.Insert($rulesIdx, $grp[$k]) }
    Write-Host '  CN 直连 group inserted before rules:'
} else { Write-Host '  group already present' }

# 2) rewrite domestic process rules to point at CN 直连 (in place, preserve order)
$domestic = @('douyin.exe', 'douyin_tray.exe', 'douyin_guard.exe', 'Weixin.exe', 'WeChat.exe', 'WeChatAppEx.exe', 'Doubao.exe', 'QQ.exe', 'QQNT.exe')
$hits = 0
for ($i = 0; $i -lt $lines.Count; $i++) {
    foreach ($d in $domestic) {
        if ($lines[$i] -match ("PROCESS-NAME," + [regex]::Escape($d) + ",")) {
            $lines[$i] = "  - 'PROCESS-NAME," + $d + ",CN 直连'"
            $hits++
        }
    }
}
Write-Host ('  domestic rules rewritten: ' + $hits)

# 3) add rules for apps that had none (Doubao / QQ are often absent)
$present = ($lines -join "`n")
$toAdd = @()
foreach ($d in @('Doubao.exe', 'QQ.exe', 'QQNT.exe')) {
    if ($present -notmatch ("PROCESS-NAME," + [regex]::Escape($d) + ",")) { $toAdd += "  - 'PROCESS-NAME," + $d + ",CN 直连'" }
}
if ($toAdd.Count -gt 0) {
    for ($k = $toAdd.Count - 1; $k -ge 0; $k--) { $lines.Insert($rulesIdx + 5, $toAdd[$k]) }
    Write-Host ('  rules appended: ' + ($toAdd -join ' '))
}

[IO.File]::WriteAllLines($prof, $lines, (New-Object Text.UTF8Encoding($false)))

Write-Host ''
Write-Host '=== group section ==='
$idx = -1
for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match 'name: CN 直连') { $idx = $i; break } }
if ($idx -ge 0) { for ($i = $idx - 2; $i -le $idx + 5; $i++) { Write-Host ('  ' + $lines[$i]) } }
Write-Host ''
Write-Host '=== domestic rules ==='
$lines | Select-String -Pattern 'CN 直连' | ForEach-Object { Write-Host ('  ' + $_.Line.Trim()) }

Write-Host ''
Write-Host '=== mihomo -t ==='
$out = & $core -t -d $V -f $prof 2>&1
$out | Select-Object -Last 6 | ForEach-Object { Write-Host ('  ' + $_) }
