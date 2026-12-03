<p align="center">
  <img src="assets/logo.png" width="120" alt="paraxanthin logo">
</p>

<h1 align="center">paraxanthin</h1>

<p align="center">
  Keeps the screen awake and your Teams status green.<br>
  A tiny Windows PowerShell tray app. No admin, no installer, no services.
</p>

---

Windows marks you idle after a few minutes without input. That is when the
display dims, the lock screen appears, and Microsoft Teams flips your presence
to *Away* (the yellow dot) after five minutes.

The classic fix is a utility like [Caffeine](https://www.zhornsoftware.co.uk/caffeine/):
press a key that no app cares about, just often enough that Windows resets its
idle clock. **paraxanthin** is the same idea, written as one readable PowerShell
script with a notification-area icon.

The name is a nod to *paraxanthine*, the main metabolite of caffeine in the
human body. Same job, smaller dose.

## Features

- Presses **F15** (or F24) only while you are idle, so it never interferes with
  real typing.
- Holds the display awake with `SetThreadExecutionState`.
- Lives in the notification area. No window, no taskbar button.
- Right-click menu to pause or exit. Single instance per logon.
- No network access, no elevation, no background services.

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

3. Start it now, or just log off and on:

   ```powershell
   powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "C:\Dev\paraxanthin\paraxanthin.ps1"
   ```

A green coffee-cup icon appears in the notification area. No window is shown.

## Usage

Right-click the tray icon:

| Item | Meaning |
| --- | --- |
| `Every 60s, key F15` | Read-only status line. |
| `Keep awake` | Checked = running. Uncheck to pause; the display may dim again. |
| `Exit` | Stops the script and releases the display lock. |

That is the whole interface. While the icon is present, you stay online.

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

For the real thing, watch the display: it should no longer dim after the
configured timeout. For Teams, see the caveats below.

## How it works

1. `SendInput` injects an unassigned key (F15). `GetLastInputInfo` is checked
   first, so the key is only sent after 15 seconds without real input.
2. `SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED |
   ES_DISPLAY_REQUIRED)` keeps the display and system awake. The flag is
   re-asserted on every timer tick.
3. `System.Windows.Forms.NotifyIcon` owns the tray icon and its context menu.
4. A named mutex (`Local\CaffeineClonePS`) prevents duplicate instances.

## Limits, honestly

- **Teams presence is not only about idle.** Most tenants derive *Away* from the
  OS idle timer, which this defeats. If your tenant sets presence from the
  calendar, or you set a status manually, the dot follows that instead.
- **Synthetic input can be detected.** Some endpoint-security tooling flags
  automated keystrokes. If your employer treats presence spoofing as a policy
  violation, it probably is one. Check your IT policy before running this on a
  work machine.
- **Group Policy wins.** A machine-wide lock or logoff policy cannot be defeated
  by keep-awake tricks.
- **This is a convenience tool, not a productivity trick.** It stops your screen
  from blanking during a long read. It does not mean you should skip breaks.
  Stand up every hour.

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
```

## License

No license has been chosen yet. Ask the author before redistributing.
