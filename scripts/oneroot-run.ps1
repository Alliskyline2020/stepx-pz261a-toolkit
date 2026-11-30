param(
    [string]$Serial = 'ZYPZ261A01M68R0002G',
    [string]$Mode = 'real_cred',
    [string]$Back = 'xattr',
    [int]$Spray = 256,
    [int]$Spread = 300,
    [int]$Cpu = 7,
    [string]$ExtraEnv = '',
    [switch]$Reboot,
    [int]$SettleSec = 25,
    [int]$RunTimeoutSec = 300
)
$adb = "D:\platform-tools-latest-windows\platform-tools\adb.exe"
function ADB([string]$cmd, $t = 60) { $j = Start-Job -ScriptBlock { param($b, $sn, $c) & $b -s $sn shell $c 2>&1 } -ArgumentList $adb, $Serial, $cmd; if (Wait-Job $j -Timeout $t) { (Receive-Job $j | Out-String).TrimEnd() } else { "TIMEOUT(${t}s)"; Stop-Job $j }; Remove-Job $j -Force }

"[$(Get-Date -Format HH:mm:ss)] mode=$Mode back=$Back spray=$Spray spread=$Spread cpu=$Cpu extra='$ExtraEnv' reboot=$Reboot"
if ($Reboot) {
    & $adb -s $Serial reboot 2>&1 | Out-Null
    $sw = [Diagnostics.Stopwatch]::StartNew(); $ok = $false
    while ($sw.Elapsed.TotalSeconds -lt 240) { Start-Sleep -Seconds 3; $bc = (& $adb -s $Serial shell getprop sys.boot_completed 2>$null | Out-String).Trim(); if ($bc -eq '1') { $ok = $true; break } }
    "reboot -> boot_completed=$ok after $([int]$sw.Elapsed.TotalSeconds)s"
    if (-not $ok) { return }
    Start-Sleep -Seconds $SettleSec
}
"[$(Get-Date -Format HH:mm:ss)] pre: uptime=$(ADB 'cut -d. -f1 /proc/uptime') park=$(ADB 'ls /data/local/tmp/oneroot/PARKED 2>/dev/null | wc -l')"
ADB "rm -f /data/local/tmp/oneroot/PARKED; mkdir -p /sdcard/Download/DSH-Go" | Out-Null
$envs = "MGR=com.sukisu.nova MODE=$Mode SPRAY_BACK=$Back SPRAY=$Spray SPREAD=$Spread CPU=$Cpu $ExtraEnv".Trim()
$t0 = Get-Date
$out = ADB "cd /data/local/tmp/oneroot && $envs sh ./one.sh 2>&1" $RunTimeoutSec
"[$(Get-Date -Format HH:mm:ss)] run elapsed: $([int]((Get-Date) - $t0).TotalSeconds)s"
($out -split "`n" | Where-Object { $_ -notmatch '^\[prepko\]|^MGR=|^STEP=manager' }) -join "`n"
"--- exp log (key lines) ---"
$log = ADB "tail -n 120 /sdcard/Download/DSH-Go/nova-exp.log 2>&1"
($log -split "`n" | Where-Object { $_ -match '^\[|^==|RESULT|slide|host |oracle|reclaim|fire|PARKED|cred|ksu|enforce|abort|fail|hit|miss|inject|forge|uid' } | Select-Object -Last 60) -join "`n"
"--- state ---"
"modules: $(ADB "grep -E '^(kernelsu|dshtestx|ksu) ' /proc/modules 2>/dev/null | head -2")"
"parked: $(ADB 'ls /data/local/tmp/oneroot/PARKED 2>/dev/null | wc -l')   su: $(ADB 'su -c id 2>&1 | head -1')   enforce: $(ADB 'getenforce')"
