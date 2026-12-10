# Keeps Lenovo's thermal (ITS) mode on Extreme Performance.
#
# Lenovo laptops have a manufacturer power mode, switched with Fn+Q, that caps the
# processor regardless of the Windows power mode. This script asks Lenovo's own
# signed PowerBattery.dll which mode is active and, if it is not the wanted one,
# sets it. It runs for a second and exits; nothing stays running.
#
# Lenovo mode numbers: 1 Intelligent Cooling, 2 Battery Saving, 3 Extreme Performance.
#
# Needs: PowerBattery.dll (Lenovo, from Lenovo Vantage) beside this script, and the
# "Lenovo Notebook ITS Service" (LITSSVC) running. No administrator rights.
# Log: lenovo-mode.log beside this script.
param(
    [ValidateSet(1, 2, 3)][int]$Wanted = 3
)

$ErrorActionPreference = 'Stop'
$dll = Join-Path $PSScriptRoot 'PowerBattery.dll'
$log = Join-Path $PSScriptRoot 'lenovo-mode.log'
$names = @{ 0 = 'None'; 1 = 'IntelligentCooling'; 2 = 'BatterySaving'; 3 = 'ExtremePerformance' }

function Write-Log([string]$text) {
    $line = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $text
    try {
        Add-Content -Path $log -Value $line -Encoding ascii
        $all = Get-Content -Path $log
        if ($all.Count -gt 600) { $all | Select-Object -Last 400 | Set-Content -Path $log -Encoding ascii }
    } catch { }
}

function Get-ModeName([int]$m) {
    if ($names.ContainsKey($m)) { return $names[$m] }
    return "unknown($m)"
}

try {
    if (-not (Test-Path -LiteralPath $dll)) { throw "PowerBattery.dll not found beside the script" }
    $sig = Get-AuthenticodeSignature -LiteralPath $dll
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Lenovo') {
        throw "PowerBattery.dll signature is $($sig.Status), signer '$($sig.SignerCertificate.Subject)' - not loading it"
    }

    $escaped = $dll.Replace('\', '\\')
    $code = @"
using System;
using System.Runtime.InteropServices;

public static class LenovoItsMode
{
    [DllImport("$escaped", EntryPoint = "??0CIntelligentCooling@PowerBattery@@QEAA@XZ", ExactSpelling = true, CallingConvention = CallingConvention.Cdecl, SetLastError = true)]
    private static extern IntPtr Ctor(IntPtr self);

    [DllImport("$escaped", EntryPoint = "?GetITSMode@CIntelligentCooling@PowerBattery@@QEAAHAEAHAEAW4ITSMode@12@@Z", ExactSpelling = true, CallingConvention = CallingConvention.Cdecl, SetLastError = true)]
    private static extern int GetITSMode(IntPtr self, ref int first, ref int mode);

    [DllImport("$escaped", EntryPoint = "?SetITSMode@CIntelligentCooling@PowerBattery@@QEAAHAEAW4ITSMode@12@@Z", ExactSpelling = true, CallingConvention = CallingConvention.Cdecl, SetLastError = true)]
    private static extern int SetITSMode(IntPtr self, ref int mode);

    private static IntPtr NewSelf()
    {
        IntPtr self = Marshal.AllocHGlobal(512);
        for (int i = 0; i < 512; i++) { Marshal.WriteByte(self, i, 0); }
        Ctor(self);
        return self;
    }

    // Returns the mode number, or a negative number when the call failed.
    public static int Read()
    {
        IntPtr self = NewSelf();
        try
        {
            int first = -1;
            int mode = -1;
            int rc = GetITSMode(self, ref first, ref mode);
            if (rc != 0) { return -100 - Math.Abs(rc); }
            return mode;
        }
        finally { Marshal.FreeHGlobal(self); }
    }

    public static int Set(int wanted)
    {
        IntPtr self = NewSelf();
        try
        {
            int mode = wanted;
            return SetITSMode(self, ref mode);
        }
        finally { Marshal.FreeHGlobal(self); }
    }
}
"@
    Add-Type -TypeDefinition $code

    # The Lenovo service can lag behind sign-in or wake; try a few times.
    $before = -1
    for ($i = 1; $i -le 4; $i++) {
        $before = [LenovoItsMode]::Read()
        if ($before -ge 1 -and $before -le 3) { break }
        Start-Sleep -Seconds 5
    }
    if ($before -lt 1 -or $before -gt 3) { throw "could not read the mode (got $before after 4 tries)" }

    if ($before -eq $Wanted) {
        Write-Log ("OK already {0}" -f (Get-ModeName $before))
        exit 0
    }

    $rc = [LenovoItsMode]::Set($Wanted)
    Start-Sleep -Seconds 2
    $after = [LenovoItsMode]::Read()
    if ($after -eq $Wanted) {
        Write-Log ("CHANGED {0} -> {1} (set returned {2})" -f (Get-ModeName $before), (Get-ModeName $after), $rc)
        exit 0
    }
    Write-Log ("ERROR set returned {0}; mode was {1}, is {2}, wanted {3}" -f $rc, (Get-ModeName $before), (Get-ModeName $after), (Get-ModeName $Wanted))
    exit 2
} catch {
    Write-Log ("ERROR " + ($_.Exception.Message -replace '\s+', ' '))
    exit 1
}
