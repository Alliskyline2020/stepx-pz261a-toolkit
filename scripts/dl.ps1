param(
    [Parameter(Mandatory = $true)][string]$Url,
    [Parameter(Mandatory = $true)][string]$Out,
    [int]$Segments = 1,
    [string]$ExtractTo = ''
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$dl = Split-Path -Parent $Out
New-Item -ItemType Directory -Force -Path $dl | Out-Null
$t0 = Get-Date
Write-Output ("start {0:HH:mm:ss} segments={1} -> {2}" -f $t0, $Segments, (Split-Path -Leaf $Out))

$head = Invoke-WebRequest -Uri $Url -Method Head -UseBasicParsing -TimeoutSec 90 -SkipHttpErrorCheck
$len = 0
[void][long]::TryParse((($head.Headers['Content-Length']) -join ''), [ref]$len)
if ($len -le 0) {
    # HEAD did not report a length (e.g. dl.google.com): probe with a tiny ranged GET
    $probe = Invoke-WebRequest -Uri $Url -Method Get -Headers @{ Range = 'bytes=0-0' } -UseBasicParsing -TimeoutSec 90 -SkipHttpErrorCheck
    $cr = ($probe.Headers['Content-Range']) -join ''
    if ($cr -match '/(\d+)\s*$') { $len = [long]$Matches[1] }
}
if ($len -le 0) { $Segments = 1; Write-Output 'total bytes: unknown (single stream, verified by curl exit code)' }
else { Write-Output ("total bytes: {0:N1} MB" -f ($len / 1MB)) }

function Get-CurlArgs([string]$url, [string]$outFile, [string]$range) {
    $a = @('-sS', '-L', '--retry', '10', '--retry-delay', '5', '--retry-all-errors')
    if ($range) { $a += @('-r', $range) }
    $a += @('-o', $outFile, $url)
    return $a
}

if ($Segments -le 1) {
    if (Test-Path $Out) { Remove-Item $Out -Force }
    $p = Start-Process -FilePath 'curl.exe' -ArgumentList (@('-f') + (Get-CurlArgs $Url $Out '')) -PassThru -WindowStyle Hidden
    $last = 0
    while (-not $p.HasExited) {
        Start-Sleep -Seconds 20
        $done = if (Test-Path $Out) { (Get-Item $Out).Length } else { 0 }
        if ($done -ne $last) {
            $pct = if ($len -gt 0) { ('({0:P0})' -f ($done / $len)) } else { '' }
            Write-Output ("{0:HH:mm:ss}  {1,8:N1} MB  {2}  {3:N2} MB/s" -f (Get-Date), ($done / 1MB), $pct, (($done / 1MB) / [math]::Max(1, ((Get-Date) - $t0).TotalSeconds))); $last = $done
        }
    }
    if ($p.ExitCode -ne 0) { Write-Output ("CURL FAILED exit={0}" -f $p.ExitCode); exit 3 }
} else {
    $pd = "$Out.parts"
    New-Item -ItemType Directory -Force -Path $pd | Out-Null
    Get-ChildItem $pd -File -ErrorAction SilentlyContinue | Remove-Item -Force
    $chunk = [math]::Ceiling($len / $Segments)
    $procs = @()
    for ($i = 0; $i -lt $Segments; $i++) {
        $a = [long]$i * $chunk
        $b = [math]::Min($len - 1, $a + $chunk - 1)
        if ($a -gt $b) { break }
        $part = Join-Path $pd ("part{0}" -f $i)
        $procs += (Start-Process -FilePath 'curl.exe' -ArgumentList (Get-CurlArgs $Url $part "$a-$b") -PassThru -WindowStyle Hidden)
    }
    $last = 0
    while ($procs | Where-Object { -not $_.HasExited }) {
        Start-Sleep -Seconds 20
        $done = (Get-ChildItem $pd -File | Measure-Object Length -Sum).Sum
        if ($done -ne $last) { Write-Output ("{0:HH:mm:ss}  {1,8:N1} MB  ({2:P0})  {3:N2} MB/s" -f (Get-Date), ($done / 1MB), ($done / $len), (($done / 1MB) / ((Get-Date) - $t0).TotalSeconds)); $last = $done }
    }
    $fs = [IO.File]::Create($Out)
    for ($i = 0; $i -lt $Segments; $i++) {
        $pf = Join-Path $pd ("part{0}" -f $i)
        if (Test-Path $pf) { $bytes = [IO.File]::ReadAllBytes($pf); $fs.Write($bytes, 0, $bytes.Length) }
    }
    $fs.Close()
    Remove-Item $pd -Recurse -Force -ErrorAction SilentlyContinue
}

$size = (Get-Item $Out).Length
$ok = if ($len -gt 0) { $size -eq $len } else { $size -gt 0 }
Write-Output ("end {0:HH:mm:ss}  size={1:N1} MB expected={2:N1} MB  ok={3}" -f (Get-Date), ($size / 1MB), ($len / 1MB), $ok)
if (-not $ok) { Write-Output 'DOWNLOAD INCOMPLETE'; exit 2 }

if ($ExtractTo) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    New-Item -ItemType Directory -Force -Path $ExtractTo | Out-Null
    [IO.Compression.ZipFile]::ExtractToDirectory($Out, $ExtractTo)
    Write-Output ("extracted to {0}: {1}" -f $ExtractTo, ((Get-ChildItem $ExtractTo | Select-Object -ExpandProperty Name) -join ', '))
}
Write-Output ("DONE {0:HH:mm:ss}" -f (Get-Date))
