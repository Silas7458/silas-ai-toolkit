# pin.ps1 - keep the orb overlay window pinned top-most in the bottom-right
# corner, continuously, so it never falls behind the terminal or into the
# taskbar. DPI-aware (correct corner on scaled displays); re-pins without
# stealing focus; restores it if it gets minimized. Ctrl+C to stop. ASCII only.

Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System; using System.Runtime.InteropServices;
public class WT {
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int cx, int cy, uint f);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
}
"@

[void][WT]::SetProcessDPIAware()
$W = 240; $H = 240
$HWND_TOPMOST = [IntPtr](-1)
$SWP_NOACTIVATE = 0x10        # re-pin without stealing focus from the terminal
$SW_SHOWNOACTIVATE = 4

Write-Output "pinning the orb overlay (Ctrl+C to stop)"
while ($true) {
  $p = Get-Process chrome -ErrorAction SilentlyContinue |
    Where-Object { $_.MainWindowTitle -like '*Brother*' -and $_.MainWindowHandle -ne 0 } |
    Select-Object -First 1
  if ($p) {
    $h = $p.MainWindowHandle
    if ([WT]::IsIconic($h)) { [void][WT]::ShowWindow($h, $SW_SHOWNOACTIVATE) }
    $scr = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $x = $scr.Right - $W - 20
    $y = $scr.Bottom - $H - 20
    [void][WT]::SetWindowPos($h, $HWND_TOPMOST, $x, $y, $W, $H, $SWP_NOACTIVATE)
  }
  Start-Sleep -Milliseconds 700
}
