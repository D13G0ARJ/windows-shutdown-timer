<p align="center">
  <img src="assets/icon.svg" width="104" alt="Apagado Pro icon">
</p>

<h1 align="center">Apagado Pro</h1>

<p align="center">
  A modern shutdown &amp; restart timer for Windows.<br>
  Live countdown, alerts with snooze before it happens, and a graceful close of your apps and Docker containers.
</p>

<p align="center">
  <a href="https://github.com/D13G0ARJ/windows-shutdown-timer/releases/latest/download/ApagadoPro.zip"><b>⬇ Download for Windows</b></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/D13G0ARJ/windows-shutdown-timer/releases/latest/download/ApagadoPro.apk"><b>📱 Android app</b></a>
  &nbsp;·&nbsp;
  <a href="README.es.md">Leer en español</a>
</p>

<p align="center">
  <img src="assets/screenshots/en-counting.png" width="300" alt="Countdown">
  <img src="assets/screenshots/en-settings.png" width="300" alt="Settings">
</p>
<p align="center">
  <img src="assets/screenshots/en-alert.png" width="420" alt="Alert before shutdown">
</p>

Nothing to install: it's a PowerShell script with a WPF interface, both built into Windows. No admin rights needed.

## Features

| | |
|---|---|
| **Live countdown** | A ring that drains with the time left (`01:23:45`) and the exact shutdown time. It turns orange/red in the last 5 minutes. |
| **Shut down or restart** | Pick one with a toggle. |
| **In X time** | Hours and minutes with − / + buttons (hold to repeat), mouse wheel or typing. Presets: 15m, 30m, 1h, 1h 30, 2h, 3h. |
| **At a set time** | e.g. `23:30`. If that time has already passed today, it's scheduled for tomorrow. |
| **Alert before shutdown** | At 5 minutes and at 1 minute a window pops up on top of everything with **+15 min**, **+30 min** and **Cancel**. Optional sound. |
| **Graceful close** | 40 seconds before shutdown it stops Docker containers (`docker stop`) and closes every window as if you clicked its X, so VS Code, browsers, Slack and others save their state. |
| **System tray** | Hover the icon to see the time left. Right-click: Open, Snooze 15 min, Cancel, Exit. |
| **Remembers the schedule** | Close and reopen the app and the countdown is still there. |
| **Single instance** | Opening it again brings the existing window to the front, even from the tray. |
| **Control from your phone** | Optional Android app to schedule, snooze and cancel from your phone on the same Wi-Fi. See below. |
| **Spanish / English** | Follows your Windows language. You can change it in Settings. |
| **Shortcuts** | `Enter` schedules, `Esc` sends it to the tray. |

## Control from your phone (Android)

<p align="center">
  <img src="assets/screenshots/en-phone-app.png" width="260" alt="Android app">
  <img src="assets/screenshots/en-phone.png" width="300" alt="Pairing code on the PC">
</p>

1. On the PC: **⚙ Settings → turn on “Control from your phone”**. Windows asks once for permission to add a firewall rule (private networks only).
2. **[Download `ApagadoPro.apk`](https://github.com/D13G0ARJ/windows-shutdown-timer/releases/latest/download/ApagadoPro.apk)** on your phone and install it (Android may ask you to allow installing apps from your browser).
3. Open the app: it finds the PC on your Wi-Fi (or type its IP). Press **Pair a phone** on the PC and enter the 4-digit code.

The phone and the PC talk directly over your local network (ports 8790/8791); nothing goes through the internet. The code expires in 3 minutes, and each paired phone gets its own key, which you can revoke with **Unpair all**. Turning the option off closes the ports.

## Installation

1. **[Download `ApagadoPro.zip`](https://github.com/D13G0ARJ/windows-shutdown-timer/releases/latest/download/ApagadoPro.zip)** and extract it somewhere it can stay, for example `Documents\ApagadoPro`.
2. **Double-click `Instalar.bat`** (*install*). It creates an **Apagado Pro** shortcut with its icon on the **Desktop** and in the **Start menu**, so you can also find it by searching in Windows. It also unblocks the downloaded files.
3. Open **Apagado Pro**.

> If you move the folder later, run `Instalar.bat` again so the shortcuts point to the new location.

**To uninstall:** double-click **`Desinstalar.bat`** (*uninstall*) to remove the shortcuts, then delete the folder.

**`Cancelar apagado (rapido).bat`** (*quick cancel*) cancels any scheduled shutdown without opening the app.

Requirements: Windows 10 or 11 with Windows PowerShell 5.1, which is included.

## How it works

- The shutdown is scheduled with Windows' own `shutdown.exe /s` (or `/r`) `/t <seconds>`, so **it stays scheduled even if you close the app**.
- Snoozing cancels the shutdown (`shutdown /a`) and schedules it again with the new time.
- Windows can't be queried for a pending shutdown, so the app saves the target time in `%LOCALAPPDATA%\ApagadoPro\estado.json` and throws it away if that time has passed or the PC restarted since.
- **The app itself** shows the alerts and does the graceful close, so it must be running, at least in the tray. If you close the window while a shutdown is pending, the app stays in the tray. To quit completely: right-click the icon > **Exit**.

## Notes

- When a timeout is used, Windows **force-closes apps** at shutdown. That's why the graceful close exists: it gives apps 40 seconds to close properly first.
- Windows services (MySQL, SQL Server, etc.) are stopped cleanly by Windows itself.
- If you cancel from outside with `shutdown -a`, the app won't know and will keep showing the countdown. Use **Cancel** or `Cancelar apagado (rapido).bat`, which also clear the saved state.
- The alert shows over normal windows and *borderless windowed* games. Games in exclusive fullscreen may cover it.

## Project structure

```
ApagadoPro.ps1                  The app (WPF UI + logic + ES/EN strings)
Instalar.bat / Desinstalar.bat  Create / remove the shortcuts
Abrir Apagado Pro.bat           Run the app without installing
Cancelar apagado (rapido).bat   Cancel the shutdown instantly
assets/icon.svg                 Source icon (vector)
assets/icon.ico, icon.png       Windows icon, generated from the SVG
assets/screenshots/             README screenshots (ES and EN)
movil/                          Android app (Capacitor + React)
tools/instalar.ps1              Install/uninstall logic
tools/build-icon.ps1            Rebuilds icon.ico and icon.png
tools/build-android-icons.ps1   Images for the Android icon
```

### Development

```powershell
# Regenerate the README screenshots (never calls shutdown.exe in this mode)
powershell -ExecutionPolicy Bypass -STA -File ApagadoPro.ps1 -Lang en -Screenshots assets\screenshots
powershell -ExecutionPolicy Bypass -STA -File ApagadoPro.ps1 -Lang es -Screenshots assets\screenshots

# Rebuild the icon after editing assets/icon.svg (and its copy in tools/build-icon.ps1)
powershell -ExecutionPolicy Bypass -STA -File tools\build-icon.ps1
```

Android app (needs Node.js and Android Studio):

```powershell
cd movil
npm install
npm run android          # builds the web part and copies it to android/
cd android; .\gradlew assembleRelease
```

To add a language, copy the `es` or `en` block in `$script:Strings` inside `ApagadoPro.ps1` and translate it.

## License

[MIT](LICENSE)
