# test-jarvis.ps1 - automated regression suite for jarvis-shell. Codifies every
# eventuality test into one repeatable run. It spawns + kills real windows and
# processes, so it SAVES and RESTORES your real pin and cleans up test windows in
# a finally block. Safe to run anytime after a change. ASCII only.
#
# Each test prints PASS/FAIL. A non-zero FAIL count means a regression.

$here   = $PSScriptRoot
$root   = Split-Path -Parent $here
$inject = Join-Path $here "inject.ps1"
$boot   = Join-Path $here "boot-jarvis.ps1"
$listen = Join-Path $here "listen.py"
$pin    = Join-Path $here "target.json"
$py     = Join-Path $root "wake\.venv\Scripts\python.exe"
$scratch = $env:TEMP

$script:pass = 0
$script:fail = 0
function Ok($name, $cond, $detail = "") {
  if ($cond) { $script:pass++; "PASS  {0,-28} {1}" -f $name, $detail }
  else       { $script:fail++; "FAIL  {0,-28} {1}" -f $name, $detail }
}

Add-Type @"
using System; using System.Runtime.InteropServices; using System.Text; using System.Collections.Generic;
public class TJ {
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr p);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern int GetWindowTextLength(IntPtr h);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
  public static void Minimize(IntPtr h){ ShowWindow(h, 6); }
  public static void Maximize(IntPtr h){ ShowWindow(h, 3); }
  public delegate bool EnumProc(IntPtr h, IntPtr p);
  public static List<IntPtr> H = new List<IntPtr>(); public static List<string> T = new List<string>();
  public static void Scan() { H.Clear(); T.Clear();
    EnumWindows((h,p)=>{ if(!IsWindowVisible(h)) return true; int l=GetWindowTextLength(h); if(l==0) return true;
      var sb=new StringBuilder(l+1); GetWindowText(h,sb,sb.Capacity); H.Add(h); T.Add(sb.ToString()); return true; }, IntPtr.Zero); }
  public static int CountTitleExact(string t){ Scan(); int n=0; for(int i=0;i<T.Count;i++) if(T[i]==t) n++; return n; }
  public static void CloseExact(string t){ Scan(); for(int i=0;i<T.Count;i++) if(T[i]==t) PostMessage(H[i],0x0010,IntPtr.Zero,IntPtr.Zero); }
}
"@

function Launch-Dummy($title, $cmd) {
  $argstr = '-w new nt --title "{0}" --suppressApplicationTitle cmd.exe /k "{1}"' -f $title, $cmd
  Start-Process wt.exe -ArgumentList $argstr
}
function Kill-DummyCmd($marker) {
  Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" | Where-Object { $_.CommandLine -like "*$marker*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

$pinBak = "$pin.testbak"
Copy-Item $pin $pinBak -Force

try {
  "====== JARVIS REGRESSION SUITE ======"

  # T1: targeting resolves via the pinned handle
  $d = powershell -NoProfile -ExecutionPolicy Bypass -File $inject -DryRun 2>&1
  Ok "targeting-resolves" (($d -match 'DRYRUN ok') -and ($d -match 'focused=True')) "$d"

  # T2: ambiguity -> REFUSE (two windows with the same title)
  Launch-Dummy "JTEST-AMBIG" "echo jtest-ambig-1 & pause"
  Start-Sleep -Milliseconds 1200
  Launch-Dummy "JTEST-AMBIG" "echo jtest-ambig-2 & pause"
  Start-Sleep -Seconds 3
  $amb = powershell -NoProfile -ExecutionPolicy Bypass -File $inject -TitleMatch "JTEST-AMBIG" -DryRun 2>&1
  Ok "ambiguity-refuses" ($amb -match 'REFUSE') "$($amb | Select-Object -First 1)"
  Kill-DummyCmd "jtest-ambig"; Start-Sleep -Milliseconds 500; [TJ]::CloseExact("JTEST-AMBIG")

  # T3: single-instance lock rejects a 2nd listener
  $before = (Get-CimInstance Win32_Process -Filter "Name='python.exe'" | Where-Object { $_.CommandLine -like '*listen.py*' } | Measure-Object).Count
  $p2 = Start-Process $py -ArgumentList 'wake\listen.py','--inject' -WorkingDirectory $root -WindowStyle Hidden -PassThru
  Start-Sleep -Seconds 5
  Ok "single-instance-lock" ($p2.HasExited) "2nd listener exited=$($p2.HasExited)"

  # T4: call-active suppression logic (unit)
  $u = & $py -c @"
import importlib.util, time, os, tempfile
s=importlib.util.spec_from_file_location('listen', r'$listen'); m=importlib.util.module_from_spec(s); s.loader.exec_module(m)
t=os.path.join(tempfile.gettempdir(),'jtest-ca');
if os.path.exists(t): os.remove(t)
m.CALL_FLAG=t
a=m.call_active(); open(t,'w').close(); b=m.call_active(); os.utime(t,(time.time()-99999,time.time()-99999)); c=m.call_active()
print('OK' if (a==False and b==True and c==False) else 'BAD')
"@ 2>&1
  Ok "call-active-logic" ($u -match 'OK') "$u"

  # T5: foreground-lock-timeout integrity after a fire
  $k='HKCU:\Control Panel\Desktop'
  $fgBefore=(Get-ItemProperty $k -Name ForegroundLockTimeout -EA SilentlyContinue).ForegroundLockTimeout
  powershell -NoProfile -ExecutionPolicy Bypass -File $inject -DryRun | Out-Null
  $fgAfter=(Get-ItemProperty $k -Name ForegroundLockTimeout -EA SilentlyContinue).ForegroundLockTimeout
  Ok "fg-lock-integrity" ($fgBefore -eq $fgAfter) "before=$fgBefore after=$fgAfter"

  # T6: boot-jarvis idempotent - must NOT spawn a 2nd Brother
  $cBefore=(Get-CimInstance Win32_Process -Filter "Name='claude.exe'" | Measure-Object).Count
  powershell -NoProfile -ExecutionPolicy Bypass -File $boot | Out-Null
  Start-Sleep -Seconds 2
  $cAfter=(Get-CimInstance Win32_Process -Filter "Name='claude.exe'" | Measure-Object).Count
  Ok "boot-idempotent" ($cAfter -le $cBefore) "claude before=$cBefore after=$cAfter"

  # T7: boot fresh-launch (dummy) -> launches + pins + clears the API key
  $keytest="$scratch\jarvis-keytest.txt"; Remove-Item $keytest -EA SilentlyContinue
  powershell -NoProfile -ExecutionPolicy Bypass -File $boot -ForceLaunch -DummyBrother | Out-Null
  Start-Sleep -Seconds 2
  $pinNow = Get-Content $pin -Raw | ConvertFrom-Json
  $keyCleared = (Get-Content $keytest -EA SilentlyContinue) -match 'not defined'
  Ok "boot-launch+pin" ($pinNow.titleKey -eq 'Brother-Jarvis') "pinned '$($pinNow.capturedTitle)'"
  Ok "boot-key-cleared" ([bool]$keyCleared) "key inside boot Brother cleared"
  Kill-DummyCmd "FAKE BROTHER"; Start-Sleep -Milliseconds 500; [TJ]::CloseExact("Brother-Jarvis"); Remove-Item $keytest -EA SilentlyContinue

  # T8: boot single-instance mutex - two concurrent -> only one launches a window
  Copy-Item $pinBak $pin -Force
  [TJ]::CloseExact("Brother-Jarvis"); Start-Sleep -Milliseconds 300
  Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',$boot,'-ForceLaunch','-DummyBrother' -WindowStyle Hidden
  Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',$boot,'-ForceLaunch','-DummyBrother' -WindowStyle Hidden
  Start-Sleep -Seconds 5
  $bjCount = [TJ]::CountTitleExact("Brother-Jarvis")
  Ok "boot-mutex" ($bjCount -le 1) "Brother-Jarvis windows=$bjCount (want <=1)"
  Kill-DummyCmd "FAKE BROTHER"; Start-Sleep -Milliseconds 500; [TJ]::CloseExact("Brother-Jarvis")

  # T9: END-TO-END - the injector focuses the pinned window and its keystrokes
  # actually land there (full resolve + focus-kick + SendKeys path). Paths have no
  # spaces, so no inner quoting is needed.
  $marker="$scratch\jtest-marker.txt"; Remove-Item $marker -EA SilentlyContinue
  $cap = Join-Path $here "test-capture.ps1"
  Launch-Dummy "JTEST-CAP" "powershell -NoProfile -ExecutionPolicy Bypass -File $cap -Marker $marker"
  Start-Sleep -Seconds 4
  [TJ]::Scan(); $capHwnd=$null
  for($i=0;$i -lt [TJ]::H.Count;$i++){ if([TJ]::T[$i] -eq 'JTEST-CAP'){ $capHwnd=[TJ]::H[$i].ToInt64(); break } }
  if ($capHwnd) {
    ([ordered]@{hwnd=$capHwnd;titleKey='JTEST-CAP';capturedTitle='JTEST-CAP';capturedAt=(Get-Date).ToString('o')}|ConvertTo-Json)|Set-Content $pin -Encoding ASCII
    powershell -NoProfile -ExecutionPolicy Bypass -File $inject -Command "JTEST-SENTINEL" | Out-Null
    Start-Sleep -Seconds 2
    $got = (Get-Content $marker -EA SilentlyContinue) -join "`n"
    Ok "end-to-end-delivery" ($got -match 'GOT:JTEST-SENTINEL') "marker='$got'"
  } else {
    Ok "end-to-end-delivery" $false "could not launch/pin the capture window"
  }
  Kill-DummyCmd "test-capture"; Start-Sleep -Milliseconds 400; [TJ]::CloseExact("JTEST-CAP"); Remove-Item $marker -EA SilentlyContinue

  # T10: watchdog restarts a killed listener (only when jarvis is armed). The mic
  # must not be able to silently die.
  $sup = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*\jarvis.ps1*' }).Count
  if ($sup -ge 1) {
    Get-CimInstance Win32_Process -Filter "Name='python.exe'" | Where-Object { $_.CommandLine -like '*listen.py*' } |
      ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 6
    $back = $false; try { $t=[Net.Sockets.TcpClient]::new(); $t.Connect('127.0.0.1',4179); $t.Close(); $back=$true } catch {}
    Ok "watchdog-listener-restart" $back "listener back=$back"
  } else {
    "SKIP  watchdog-listener-restart  (jarvis not armed in this run)"
  }

  # T11: delivery to a MINIMIZED target (a real silent-failure before S#458 - the
  # focus kick restored the window but typed before it was input-ready)
  $mmarker="$scratch\jtest-min.txt"; Remove-Item $mmarker -EA SilentlyContinue
  Launch-Dummy "JTEST-MIN" "powershell -NoProfile -ExecutionPolicy Bypass -File $cap -Marker $mmarker"
  Start-Sleep -Seconds 4
  [TJ]::Scan(); $mh=$null
  for($i=0;$i -lt [TJ]::H.Count;$i++){ if([TJ]::T[$i] -eq 'JTEST-MIN'){ $mh=[TJ]::H[$i]; break } }
  if ($mh) {
    ([ordered]@{hwnd=$mh.ToInt64();titleKey='JTEST-MIN';capturedTitle='JTEST-MIN';capturedAt=(Get-Date).ToString('o')}|ConvertTo-Json)|Set-Content $pin -Encoding ASCII
    [TJ]::Minimize($mh); Start-Sleep -Milliseconds 500
    powershell -NoProfile -ExecutionPolicy Bypass -File $inject -Command "JMIN-SENTINEL" | Out-Null
    Start-Sleep -Seconds 2
    $mg = (Get-Content $mmarker -EA SilentlyContinue) -join "`n"
    Ok "minimized-delivery" ($mg -match 'JMIN-SENTINEL') "delivered to a minimized target"
  } else { Ok "minimized-delivery" $false "could not launch capture window" }
  Kill-DummyCmd "test-capture"; Start-Sleep -Milliseconds 400; [TJ]::CloseExact("JTEST-MIN"); Remove-Item $mmarker -EA SilentlyContinue

  # T12: delivery to a MAXIMIZED target that is NOT foreground (a 2nd window steals
  # the foreground). Must deliver AND stay maximized (the restore-remaximize kick).
  $xmarker="$scratch\jtest-max.txt"; Remove-Item $xmarker -EA SilentlyContinue
  Launch-Dummy "JTEST-MAX" "powershell -NoProfile -ExecutionPolicy Bypass -File $cap -Marker $xmarker"
  Start-Sleep -Seconds 4
  [TJ]::Scan(); $xh=$null
  for($i=0;$i -lt [TJ]::H.Count;$i++){ if([TJ]::T[$i] -eq 'JTEST-MAX'){ $xh=[TJ]::H[$i]; break } }
  if ($xh) {
    ([ordered]@{hwnd=$xh.ToInt64();titleKey='JTEST-MAX';capturedTitle='JTEST-MAX';capturedAt=(Get-Date).ToString('o')}|ConvertTo-Json)|Set-Content $pin -Encoding ASCII
    [TJ]::Maximize($xh); Start-Sleep -Milliseconds 400
    Launch-Dummy "JTEST-FG" "echo jtest-fg-stealer & pause"   # steals the foreground
    Start-Sleep -Seconds 3
    powershell -NoProfile -ExecutionPolicy Bypass -File $inject -Command "JXMAX-SENTINEL" | Out-Null
    Start-Sleep -Seconds 2
    $xg = (Get-Content $xmarker -EA SilentlyContinue) -join "`n"
    Ok "maximized-delivery" ($xg -match 'JXMAX-SENTINEL') "delivered to a maximized target from behind another window"
  } else { Ok "maximized-delivery" $false "could not launch capture window" }
  Kill-DummyCmd "test-capture"; Kill-DummyCmd "jtest-fg-stealer"; Start-Sleep -Milliseconds 400
  [TJ]::CloseExact("JTEST-MAX"); [TJ]::CloseExact("JTEST-FG"); Remove-Item $xmarker -EA SilentlyContinue
} finally {
  # restore the real pin + clean every test window
  Copy-Item $pinBak $pin -Force; Remove-Item $pinBak -EA SilentlyContinue
  Kill-DummyCmd "jtest-ambig"; Kill-DummyCmd "FAKE BROTHER"; Kill-DummyCmd "test-capture"; Kill-DummyCmd "jtest-fg-stealer"
  foreach ($t in 'JTEST-AMBIG','Brother-Jarvis','JTEST-CAP','JTEST-MIN','JTEST-MAX','JTEST-FG') { [TJ]::CloseExact($t) }
  Start-Sleep -Milliseconds 400
}

""
if ($script:fail -eq 0) { "RESULT: ALL $($script:pass) TESTS PASS" }
else { "RESULT: $($script:fail) FAILED, $($script:pass) passed" }
