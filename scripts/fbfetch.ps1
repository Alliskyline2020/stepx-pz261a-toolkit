# Minimal fastboot "fetch:" client over the legacy androidusb driver (AdbWinApi.dll).
# Read-only: only issues getvar / fetch commands. Never flashes.
param(
    [Parameter(Mandatory = $true)][string]$Serial,
    [Parameter(Mandatory = $true)][string]$OutDir,
    [string[]]$Partitions = @('boot_b', 'init_boot_b', 'vendor_boot_b', 'dtbo_b', 'vbmeta_b', 'devinfo'),
    [string]$Dll = 'D:\platform-tools-latest-windows\platform-tools\AdbWinApi.dll'
)
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class LegacyAdb {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
    public struct AdbInterfaceInfo {
        public IntPtr Next;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 512)] public string DevicePath;
        public ushort VendorId;
        public ushort ProductId;
        public byte Class;
        public byte SubClass;
        public byte Protocol;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string SerialNumber;
    }
    [DllImport("$Dll", SetLastError = false)]
    public static extern IntPtr AdbEnumInterfaces(byte usb_class_id, [MarshalAs(UnmanagedType.U1)] bool exclude_subclass, [MarshalAs(UnmanagedType.U1)] bool exclude_protocol, [MarshalAs(UnmanagedType.U1)] bool exclude_not_present, out IntPtr interfaces);
    [DllImport("$Dll", SetLastError = false)]
    public static extern void AdbCloseHandle(IntPtr h);
    [DllImport("$Dll", SetLastError = false, CharSet = CharSet.Ansi)]
    [return: MarshalAs(UnmanagedType.U1)] public static extern bool AdbCreateInterfaceByName(string name, out IntPtr h);
    [DllImport("$Dll", SetLastError = false)]
    [return: MarshalAs(UnmanagedType.U1)] public static extern bool AdbOpenDefaultBulkWriteEndpoint(IntPtr iface, out IntPtr ep);
    [DllImport("$Dll", SetLastError = false)]
    [return: MarshalAs(UnmanagedType.U1)] public static extern bool AdbOpenDefaultBulkReadEndpoint(IntPtr iface, out IntPtr ep);
    [DllImport("$Dll", SetLastError = false)]
    [return: MarshalAs(UnmanagedType.U1)] public static extern bool AdbWriteEndpointSync(IntPtr ep, byte[] data, uint size, out uint written);
    [DllImport("$Dll", SetLastError = false)]
    [return: MarshalAs(UnmanagedType.U1)] public static extern bool AdbReadEndpointSync(IntPtr ep, byte[] data, uint size, out uint read);

    public static List<AdbInterfaceInfo> List() {
        var res = new List<AdbInterfaceInfo>();
        IntPtr p;
        IntPtr enumHandle = AdbEnumInterfaces(0xFF, false, false, true, out p);
            while (p != IntPtr.Zero) { res.Add((AdbInterfaceInfo)Marshal.PtrToStructure(p, typeof(AdbInterfaceInfo))); p = ((AdbInterfaceInfo)Marshal.PtrToStructure(p, typeof(AdbInterfaceInfo))).Next; }
        if (enumHandle != IntPtr.Zero) AdbCloseHandle(enumHandle);
        return res;
    }
}
"@

$ifaces = [LegacyAdb]::List()
"interfaces: " + (($ifaces | ForEach-Object { "{0}/{1:X4}:{2:X4} c={3:X2} s={4:X2} p={5:X2} sn={6} name='{7}'" -f $_.DevicePath, $_.VendorId, $_.ProductId, $_.Class, $_.SubClass, $_.Protocol, $_.SerialNumber, $_.DeviceName }) -join "`n            ")
$sel = $ifaces | Where-Object { $_.Class -eq 0xFF -and $_.SubClass -eq 0x42 -and $_.Protocol -eq 0x03 -and ($_.SerialNumber -ieq $Serial -or [string]::IsNullOrEmpty($_.SerialNumber)) } | Select-Object -First 1
if (-not $sel) { throw "no fastboot interface for serial $Serial" }
$iface = [IntPtr]::Zero; if (-not [LegacyAdb]::AdbCreateInterfaceByName($sel.DevicePath, [ref]$iface)) { throw "AdbCreateInterfaceByName failed" }
$wep = [IntPtr]::Zero; $rep = [IntPtr]::Zero
if (-not [LegacyAdb]::AdbOpenDefaultBulkWriteEndpoint($iface, [ref]$wep)) { throw "open write endpoint failed" }
if (-not [LegacyAdb]::AdbOpenDefaultBulkReadEndpoint($iface, [ref]$rep)) { throw "open read endpoint failed" }

function Send([string]$s) { $b = [Text.Encoding]::ASCII.GetBytes($s); $n = 0; if (-not [LegacyAdb]::AdbWriteEndpointSync($wep, $b, [uint32]$b.Length, [ref]$n)) { throw "write failed: $s" } }
function Recv([int]$ms) {
    # legacy reads block until data arrives; there is no timeout parameter, so only call when a response is expected
    $buf = New-Object byte[] 65536; $n = 0
    if (-not [LegacyAdb]::AdbReadEndpointSync($rep, $buf, [uint32]$buf.Length, [ref]$n)) { throw "read failed" }
    return , ($buf[0..([math]::Max(0, $n - 1))])
}
function Cmd([string]$s) {
    Send $s
    $acc = New-Object IO.MemoryStream
    while ($true) {
        $d = Recv 5000
        $acc.Write($d, 0, $d.Length)
        $txt = [Text.Encoding]::ASCII.GetString($acc.ToArray())
        if ($txt.StartsWith('OKAY') -or $txt.StartsWith('FAIL') -or $txt.StartsWith('DATA')) { break }
        if ($acc.Length -gt 65536) { break }
    }
    return $acc.ToArray()
}

"--- getvar max-fetch-size ---"
$r = Cmd 'getvar:max-fetch-size'; $t = [Text.Encoding]::ASCII.GetString($r); "raw: $t"
if (-not $t.StartsWith('OKAY')) { throw "device does not support fetch: $t" }
$maxFetch = [Convert]::ToUInt32(($t.Substring(4) -replace '[^0-9a-fA-F]', '').Trim(), 16)
"max-fetch-size = $maxFetch"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

foreach ($p in $Partitions) {
    $out = Join-Path $OutDir "$p.img"
    "--- fetch $p ---"
    $r = Cmd "fetch:${p}:"
    $t = [Text.Encoding]::ASCII.GetString($r)
    if (-not $t.StartsWith('DATA')) { "  FAILED: $t"; continue }
    $size = [Convert]::ToUInt32($t.Substring(4, 8), 16)
    "  size = $size bytes"
    $fs = [IO.File]::Create($out)
    $remaining = $size; $chunk = [math]::Min($maxFetch, 0x0F000000); $idle = 0
    while ($remaining -gt 0) {
        $want = [int][math]::Min($chunk, $remaining)
        $buf = New-Object byte[] $want; $n = 0
        $ok = [LegacyAdb]::AdbReadEndpointSync($rep, $buf, [uint32]$want, [ref]$n)
        if (-not $ok -or $n -eq 0) { throw "read stalled with $remaining bytes remaining" }
        $fs.Write($buf, 0, $n); $remaining -= $n
        if ($remaining -gt 0 -and $n -eq $want) { Send 'OKAY' }   # chunk ack, as the official host does
    }
    $fs.Close()
    $d = Recv 5000; $fin = [Text.Encoding]::ASCII.GetString($d)
    "  final: $fin  written: {0:N1} MB" -f ((Get-Item $out).Length / 1MB)
}
[LegacyAdb]::AdbCloseHandle($wep); [LegacyAdb]::AdbCloseHandle($rep); [LegacyAdb]::AdbCloseHandle($iface)
"DONE"
