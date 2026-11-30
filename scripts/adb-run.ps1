# Push a local .sh to the device and run it (uid 2000 by default, root with -Su).
# This is the one approved way to run anything beyond a single trivial command on the phone.
param(
    [Parameter(Mandatory = $true)][string]$Script,
    [string]$Serial = 'ZYPZ261A01M68R0002G',
    [switch]$Su,
    [string]$RemoteDir = '/data/local/tmp',
    [string]$Shell = 'sh',
    [string[]]$Args = @(),
    [int]$TimeoutSec = 900
)
$ErrorActionPreference = 'Stop'
$adb = "D:\platform-tools-latest-windows\platform-tools\adb.exe"
if (-not (Test-Path -LiteralPath $Script)) { throw "script not found: $Script" }
$name = [IO.Path]::GetFileName($Script)
$remote = "$RemoteDir/$name"

$push = & $adb -s $Serial push $Script $remote 2>&1
if ($LASTEXITCODE -ne 0) { throw "adb push failed: $push" }

$argText = ''
if ($Args.Count -gt 0) { $argText = ' ' + (($Args | ForEach-Object { if ($_ -match "[^A-Za-z0-9_./:=,-]") { throw "arg contains unsafe chars: $_" }; $_ }) -join ' ') }
$cmd = "$Shell $remote$argText"
if ($Su) { $cmd = "su -c '$cmd'" }

$job = Start-Job -ScriptBlock { param($b, $sn, $c) & $b -s $sn shell $c 2>&1 } -ArgumentList $adb, $Serial, $cmd
if (Wait-Job $job -Timeout $TimeoutSec) {
    $out = (Receive-Job $job | Out-String).TrimEnd()
    $out
    if ($out -match '(?i)\b(no closing quote|Permission denied|not found)\b' -and -not $Su) { Write-Warning "output contains shell-level errors; check quoting or use -Su" }
}
else { "TIMEOUT(${TimeoutSec}s)"; Stop-Job $job }
Remove-Job $job -Force
