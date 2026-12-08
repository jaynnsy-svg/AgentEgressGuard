$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$V = Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev'
$prof = Join-Path $V 'profiles\R0c1XNGTqHbQ.yaml'
$core = 'E:\工具\翻墙工具\Clash Verge\verge-mihomo.exe'

Copy-Item ($prof + '.bak2') $prof -Force
Write-Host '=== restored from .bak2 ==='

function Find-Line($lines, $pattern) {
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match $pattern) { return $i } }
    return -1
}

$lines = [System.Collections.Generic.List[string]]::new()
[IO.File]::ReadAllLines($prof, [Text.Encoding]::UTF8) | ForEach-Object { $lines.Add($_) }

# step 1: insert group before rules:
$r = Find-Line $lines '^rules:'
Write-Host ('  rules: at index ' + $r)
$grp = @('  - name: CN 直连', '    type: select', '    proxies:', '      - DIRECT', '')
for ($k = $grp.Count - 1; $k -ge 0; $k--) { $lines.Insert($r, $grp[$k]) }
Write-Host '  group inserted'

# step 2: re-locate rules: and insert the three new rules right after it
$r2 = Find-Line $lines '^rules:'
Write-Host ('  rules: now at index ' + $r2)
$newRules = @(
    "  - 'PROCESS-NAME,Doubao.exe,CN 直连'",
    "  - 'PROCESS-NAME,QQ.exe,CN 直连'",
    "  - 'PROCESS-NAME,QQNT.exe,CN 直连'"
)
for ($k = $newRules.Count - 1; $k -ge 0; $k--) { $lines.Insert($r2 + 1, $newRules[$k]) }
Write-Host ('  inserted ' + $newRules.Count + ' rules right after rules:')

# step 3: rewrite existing domestic DIRECT rules to CN 直连 (only inside the rules section)
$domestic = @('douyin.exe', 'douyin_tray.exe', 'douyin_guard.exe', 'Weixin.exe', 'WeChat.exe', 'WeChatAppEx.exe')
$hits = 0
$inRules = $false
for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '^rules:') { $inRules = $true; continue }
    if (-not $inRules) { continue }
    foreach ($d in $domestic) {
        if ($lines[$i] -match ("PROCESS-NAME," + [regex]::Escape($d) + ",") -and $lines[$i] -notmatch 'CN 直连') {
            $lines[$i] = "  - 'PROCESS-NAME," + $d + ",CN 直连'"
            $hits++
        }
    }
}
Write-Host ('  existing domestic rules rewritten: ' + $hits)

[IO.File]::WriteAllLines($prof, $lines, (New-Object Text.UTF8Encoding($false)))

Write-Host ''
Write-Host '=== verify structure ==='
$lines2 = [IO.File]::ReadAllLines($prof, [Text.Encoding]::UTF8)
$gi = -1; for ($i = 0; $i -lt $lines2.Count; $i++) { if ($lines2[$i] -match 'name: CN 直连') { $gi = $i; break } }
Write-Host ('  group at line ' + ($gi + 1))
for ($i = [Math]::Max(0, $gi - 1); $i -le [Math]::Min($lines2.Count - 1, $gi + 4); $i++) { Write-Host ('  ' + ($i + 1) + ': ' + $lines2[$i]) }
$r3 = Find-Line ([System.Collections.Generic.List[string]]::new([string[]]$lines2)) '^rules:'
Write-Host ('  rules: at line ' + ($r3 + 1))
for ($i = $r3; $i -le [Math]::Min($lines2.Count - 1, $r3 + 6); $i++) { Write-Host ('  ' + ($i + 1) + ': ' + $lines2[$i]) }

Write-Host ''
Write-Host '=== mihomo -t ==='
$out = & $core -t -d $V -f $prof 2>&1
$out | Select-Object -Last 5 | ForEach-Object { Write-Host ('  ' + $_) }
