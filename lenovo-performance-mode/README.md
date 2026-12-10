# Lenovo performance mode

Keeps a Lenovo laptop's thermal mode (the Fn+Q setting) on **Extreme Performance**, without installing Lenovo Vantage.

## Why

Lenovo consumer laptops have a manufacturer power mode that caps the processor regardless of the Windows power mode. Windows can read "Best performance" while Lenovo's layer holds the processor back, and nothing on screen says so.

Measured on a Yoga 9 14ITL5 (Core i7-1195G7) under a three-minute full load on all threads:

| Lenovo mode | Sustained power | Sustained speed |
|---|---|---|
| Battery Saving | 12 W | 1.8 GHz |
| Intelligent Cooling | 17 - 19 W | 2.4 - 2.6 GHz |
| Extreme Performance | 24 - 27 W | 2.9 - 3.1 GHz |

Windows reported "Best performance" in all three.

## What it does

`Set-LenovoExtremePerformance.ps1` asks Lenovo's own signed `PowerBattery.dll` which mode is active. If it is not Extreme Performance, it sets it, reads it back and writes one line to `lenovo-mode.log`. It runs for one to three seconds and exits. No service, no tray icon, nothing left running.

A scheduled task runs it at sign-in, on unlock, on wake from standby and when the power source changes.

## Requirements

- A Lenovo laptop with the **Lenovo Notebook ITS Service** (`LITSSVC`) running. This is the same service that makes Fn+Q work.
- PowerShell 7.
- `PowerBattery.dll`, Lenovo's file from Lenovo Vantage (110 KB, "Lenovo Power Battery"). It is Lenovo's property and is **not** in this repo. Sources are described in [PwshLenovoBattery](https://github.com/caiohamamura/PwshLenovoBattery) and [IdeapadToolkit](https://github.com/reagcz/IdeapadToolkit), the projects this approach comes from. The script refuses to load the file unless its digital signature is valid and signed by Lenovo.
- No administrator rights.

## Install

1. Put `Set-LenovoExtremePerformance.ps1` and `PowerBattery.dll` in one folder, for example `C:\Users\USER\tools\lenovo-performance-mode\`.
2. Run the script once by hand and read `lenovo-mode.log`. It should say `OK already ExtremePerformance` or `CHANGED ... -> ExtremePerformance`.
3. In `Lenovo-Extreme-Performance.task.xml` replace `COMPUTER\USER`, `USER-SID` and the two paths with your own, then register it:

```powershell
Register-ScheduledTask -TaskName 'Lenovo-Extreme-Performance' -Xml (Get-Content .\Lenovo-Extreme-Performance.task.xml -Raw)
```

## Undo

```powershell
Disable-ScheduledTask -TaskName 'Lenovo-Extreme-Performance'    # or Unregister-ScheduledTask
```

Then delete the folder. Fn+Q works as before.

## Limits

- Lenovo does not document this interface. An update to Lenovo's service could break it; the script then logs an `ERROR` line and leaves the mode alone.
- A Fn+Q press in the middle of a session stays until the next sign-in, unlock, wake or power change.
- It asks for Extreme Performance on battery too. Disable the task when you want a quieter or longer-lasting mode.
- Mode numbers used by Lenovo's interface: 1 Intelligent Cooling, 2 Battery Saving, 3 Extreme Performance.
