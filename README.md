<p align="center">
  <img src="assets/logo.png" width="120" alt="paraxanthin logo">
</p>

<h1 align="center">paraxanthin</h1>

<p align="center">
  Keeps the screen awake and your Teams presence green.<br>
  A PowerShell tray app. No admin rights needed.
</p>

---

Windows marks you idle after a few minutes without input. The display dims, the
lock screen appears, and Microsoft Teams switches your presence to *Away* after
five minutes.

[Caffeine](https://www.zhornsoftware.co.uk/caffeine/) solves this by pressing a
key nothing listens for, often enough that Windows resets its idle timer.
paraxanthin does the same on Windows as one PowerShell script with a tray icon.

The name comes from paraxanthine, the main metabolite of caffeine.

## Features

- Sends `F15` (or `F24`) only while the machine is idle, so it does not touch
  your real typing.
- Keeps the display awake with `SetThreadExecutionState`.
- Tray icon with pause and exit. No window or taskbar button.
- One instance per logon. No network calls.

## Requirements

- Windows 10 or Windows 11.
- Windows PowerShell 5.1 (built into Windows). PowerShell 7 works if launched
  with `-STA`.
- No admin rights. Everything runs in your own user session.

## Install

1. Clone the repository:

   ```powershell
   git clone https://github.com/Alfagun74/paraxanthin.git C:\Dev\paraxanthin
   ```

2. Create a shortcut in your Startup folder. Run this once in PowerShell; adjust
   the `-File` path if you cloned somewhere else:

   ```powershell
   $shell = New-Object -ComObject WScript.Shell
   $lnk = $shell.CreateShortcut("$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup\paraxanthin.lnk")
   $lnk.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
   $lnk.Arguments = '-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "C:\Dev\paraxanthin\paraxanthin.ps1"'
   $lnk.WindowStyle = 7
   $lnk.Save()
   ```

3. Start it now, or log off and on:

   ```powershell
   powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "C:\Dev\paraxanthin\paraxanthin.ps1"
   ```

A coffee-cup icon appears in the notification area. No window is shown.

## Usage

Right-click the tray icon:

| Item | Meaning |
| --- | --- |
| `Every 60s, key F15` | Read-only status line. |
| `Keep awake` | Checked = running. Uncheck to pause; the display may dim again. |
| `Exit` | Stops the script and releases the display lock. |

## Options

```powershell
.\paraxanthin.ps1 [-IntervalSeconds 60] [-Key F15|F24] [-NoDisplayWake] [-LogPath <file>] [-SelfTest]
```

| Parameter | Default | Description |
| --- | --- | --- |
| `-IntervalSeconds` | `60` | Seconds between checks. Keep it below your shortest idle timeout (screen dim, lock, Teams *Away*). |
| `-Key` | `F15` | Key injected. `F24` is the alternative; neither exists on normal keyboards. |
| `-NoDisplayWake` | off | Reset input idle only. The display may still sleep, Teams stays green. |
| `-LogPath` | none | Append start/stop/error lines to a file. Useful when launched hidden. |
| `-SelfTest` | off | Builds the tray UI, runs one tick, cleans up, exits. Used for verification. |

## Verification

```powershell
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\paraxanthin.ps1 -SelfTest
```

Expected output: `selftest: ok` with exit code `0`.

To check the real thing, watch the display after the configured timeout. For
Teams, see Limits.

## How it works

1. `SendInput` injects an unassigned key (F15). `GetLastInputInfo` is checked
   first, so the key goes out only after 15 seconds without real input.
2. `SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED |
   ES_DISPLAY_REQUIRED)` keeps the display and system awake. The flag is
   re-asserted on every timer tick.
3. `System.Windows.Forms.NotifyIcon` owns the tray icon and its context menu.
4. A named mutex (`Local\CaffeineClonePS`) prevents duplicate instances.

## Limits

- Teams can set presence from something other than idle. Most tenants use the OS
  idle timer, which this resets. Calendar-based status or a presence you chose by
  hand overrides it.
- Automated keystrokes can trip endpoint tooling. Many managed workstations
  classify presence spoofing as a policy violation, so check before running this
  on one.
- A Group Policy that locks or logs off on a schedule still wins.

## Uninstall

1. Right-click the tray icon, choose `Exit`.
2. Delete
   `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\paraxanthin.lnk`.
3. Delete the cloned folder.

## Repository layout

```
paraxanthin.ps1        the app
assets/make-logo.ps1   regenerates assets/logo.png (System.Drawing only)
assets/logo.png        logo
LICENSE                MIT
```

## License

MIT. See [LICENSE](LICENSE).

Copyright (c) 2026 Alper Alkan.
