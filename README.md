# Danny Fantom

**Danny Fantom** is a local, native macOS version of a Macs Fan Control–style
app, built for this machine (MacBook Pro 18,2 — Apple M1 Max, macOS 27). It
talks to the AppleSMC directly and gives you full manual control over both
fans, temperature sensors, fan curves, presets and a menu-bar readout.

> Not affiliated with CrystalIDEA (the makers of Macs Fan Control). This is a
> personal, local tool. Only install/run it on a Mac you own.

- Repo: https://github.com/Chromuhlink/dannyfantom (public)
- Project folder: `/Users/chromuh/dannyfantom`
- Installed app: `/Applications/Danny Fantom.app` (bundle id `local.dannyfantom`)

## Features

- **Two fan channels** (Left / Right) with live RPM, min/max range and current
  mode (automatic vs. forced, including detection of external controllers such
  as Macs Fan Control).
- **Three control modes per fan**
  - **Auto** — hands the fan back to macOS (`FnMd = 0`).
  - **Custom** — fixed target speed slider with Min / Mid / Max shortcuts.
  - **Sensor-based** — linear fan curve from any temperature sensor:
    min temp → min RPM, max temp → max RPM (with live computed target).
- **Temperature sensor browser** — curated Apple Silicon names (8 P-cores,
  2 E-cores, 4 GPU sensors, memory, airflow, NAND/SSD, battery, Wi-Fi) plus
  every raw SMC `T*` float sensor under “Show all SMC sensors”. Searchable;
  select a row to focus it in the history chart.
- **History charts** — 6-minute temperature and fan-speed history.
- **Menu bar item** — hottest temperature and fan RPM at a glance, fan status,
  Reset All to Auto, presets (Quiet / Maximum cooling) and Preferences.
- **Preferences** — °C/°F, refresh interval, launch at login, restore settings
  on launch, reset on quit, menu-bar contents, helper install / reinstall /
  uninstall.
- **Presets** — Quiet (minimum RPM), Maximum cooling (maximum RPM), Automatic.
- **Safety**
  - Fans return to automatic when you quit by default.
  - If the app crashes, the helper notices the controlling process died and
    returns only the fans it was controlling to automatic.
  - Fan targets are clamped to the fan's SMC min/max; only `FnMd` and `FnTg`
    can be written through the helper.

## Build & Install

Requirements: Xcode / Swift toolchain installed (Xcode 27 used here), macOS 14+.

```bash
cd /Users/chromuh/dannyfantom
./scripts/build.sh      # -> dist/Danny Fantom.app
./scripts/install.sh    # copies to /Applications and launches it
```

The app is ad-hoc signed (`codesign -s -`), which is fine for local use.

### First run — installing the helper

Reading fans and sensors works immediately. Changing fan speeds needs root, so
the app uses a tiny privileged helper:

- Binary: `/Library/PrivilegedHelperTools/local.dannyfantom.helper`
- LaunchDaemon: `/Library/LaunchDaemons/local.dannyfantom.helper.plist`
- Socket: `/var/run/local.dannyfantom.sock` (root:admin, mode 0660)
- Log: `/var/log/local.dannyfantom.helper.log`

Click **Install Helper…** in the orange banner (or Preferences → Privileged
Helper). macOS shows the standard administrator password prompt once. To
remove it: Preferences → **Uninstall…**, or manually:

```bash
sudo launchctl bootout system/local.dannyfantom.helper
sudo rm -f /Library/PrivilegedHelperTools/local.dannyfantom.helper \
           /Library/LaunchDaemons/local.dannyfantom.helper.plist \
           /var/run/local.dannyfantom.sock
```

Installing the helper also removes the older `local.fancontrol.helper` from
the earlier “Fan Control Local” build if it is still present.

### Important: other fan controllers

If **Macs Fan Control** (or any other fan tool) is running, both apps will try
to drive the same SMC keys. Danny Fantom detects Macs Fan Control and shows a
banner with a **Quit Macs Fan Control** button. Also disable/remove it from
Login Items if you want Danny Fantom to be the only controller. When Macs Fan
Control quits, macOS automatic fan control takes over again until Danny Fantom
writes its own targets.

## How it works

```
Sources/
  CSMC/                 C library: AppleSMC user-client reads/writes
  dannyd/main.c         root helper daemon (Unix socket protocol)
  DannyFantom/          SwiftUI app
    AppState.swift      polling, sensor catalog, control loop, persistence
    SMCClient.swift     Swift wrapper around CSMC (read)
    HelperClient.swift  Unix-socket client for the helper
    HelperInstaller.swift  one-time admin install/uninstall (osascript)
    LoginItem.swift     launch-at-login LaunchAgent
    Views/              ContentView, FanCard, charts, sensor table, prefs
Resources/              Info.plist, helper launchd plist, AppIcon.icns
scripts/                build.sh, install.sh, make_icon.swift
```

- The app reads all `T*` `flt` SMC keys every refresh (≈240 keys, ~10 ms) to
  display sensors and compute “Hottest sensor”, “CPU (hottest core)” (max of
  `Tp01 Tp05 Tp0D Tp0H Tp0L Tp0P Tp0X Tp0b Tp09 Tp0T`) and “GPU (hottest core)”
  (`Tg05 Tg0D Tg0L Tg0T`). The CPU/GPU/memory key names follow the documented
  M1-generation SMC layout.
- Fan control: `SETFAN <n> <rpm>` writes `FnMd = 1` then `FnTg = rpm`;
  `AUTOFAN <n>` writes `FnMd = 0`. Values are clamped to `FnMn…FnMx` by both
  the app and the helper. When a fan is forced and its measured target drifts
  from the computed target, the app re-applies it on the next tick (this also
  restores control if something resets the fan mode).
- The helper tracks which fans were forced by which client PID. If that client
  dies without resetting/detaching, the helper returns those fans to automatic.
- State (fan configs + settings) is stored in `UserDefaults` under the app
  domain `local.dannyfantom`. On first launch it migrates the saved state from
  the previous `local.fancontrol` domain (the earlier “Fan Control Local”
  build), so fan settings survive the rename. Launch-at-login writes
  `~/Library/LaunchAgents/local.dannyfantom.login.plist` pointing at the app's
  executable (enable it from `/Applications` so the path stays valid).

### Helper protocol (Unix socket, one line per request)

```
PING                     -> OK pong
VERSION                  -> OK 1.0.0
READ <key>               -> OK <size> <hexbytes>
SETFAN <index> <rpm>     -> OK <applied rpm>
AUTOFAN <index>          -> OK
DETACH                   -> OK detached   (leave fans forced; stop crash-reset tracking)
```

### Developer / test hooks

Environment variables read at launch (used for UI snapshots and smoke tests):

- `DANNYFANTOM_SNAPSHOT=/path.png` — save the main window after 3 s.
  `DANNYFANTOM_SNAPSHOT_MODE=prefs` snapshots Preferences;
  `DANNYFANTOM_SNAPSHOT_PREVIEW=1` shows sensor-based + custom cards;
  `DANNYFANTOM_SNAPSHOT_EXIT=1` quits afterwards.
- `DANNYFANTOM_SMOKE_FAN=<index>` — temporarily set a fan to min+200 RPM for a
  few seconds, then restore configs and quit (verifies the whole control path).
- `DANNYFANTOM_INSTALL_HELPER_ON_LAUNCH=1` — trigger the installer at launch.
- `DANNYFANTOM_HELPER_SOCKET=/path.sock` — override the helper socket path
  (also supported by the helper daemon for non-root testing).

### Known limitations

- The named sensor catalog is specific to this M1 Max machine; on other Macs
  you still get “Show all SMC sensors” and raw keys for curves.
- Only fan mode/target keys are supported for writes; there is no per-fan
  hardware curve table or RGB/etc. control.
- Local-only, ad-hoc signed, not notarized (intended for this Mac).
