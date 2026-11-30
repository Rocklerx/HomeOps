# HomeOps 1.3.1 (build 7)

Released 30 November 2026. Install it over any earlier version (1.0.x to
1.3.0); your servers, history, stored credentials, medicines, smart-home
devices and sync settings are kept.

HomeOps manages your Linux homelab servers directly over SSH and SFTP, on the
LAN or through Tailscale. There is no HomeOps server, and nothing is
installed on your servers. 1.3.1 is your feedback on 1.3.0 (29 November);
everything new in 1.3.0 is described further down.

Some features need a one-time setup with your accounts (Google Calendar and
Tasks, Home Assistant on C1, Smart Life, Alexa, the Apple TV, backups):
step by step in `SETUP_1.3.md`, and for the smart home click by click in
`CONNECT_HOME_DEVICES.md`. Everything else works right after updating.

## New in 1.3.1

### Settings in tabs

- Settings is no longer one long page. Five tabs at the top: **Display**
  (theme, colour mode, Liquid Glass, start page), **Accounts** (Google sync,
  Google Calendar and Tasks, Home Assistant), **Servers** (monitoring,
  alert thresholds, connections, terminal and files, discovery),
  **Security** (SSH keys, approved host keys) and **About** (data,
  diagnostics, version).
- On a phone all five tabs fit across the screen. Tap a tab or swipe the
  page sideways.

### Slide along the tab bar

- Put a finger on the phone's tab bar and slide it along the bar: the glass
  drop follows the finger, and the item under the finger opens when you
  lift it. It works straight away, or after touching and holding first
  (then the finger may also drift up or down a little). A short tap works as
  before.
- A light tick (vibration) marks each item the finger passes.

### Liquid Glass fixed

- **Clear now shows exactly what is behind the bar.** In 1.3.0 the bar
  showed a still, mirrored picture of the top of the screen on phones and
  tablets whose graphics run on OpenGL ES. Flutter 3.47 changed how those
  devices store the picture, and a correction that HomeOps' glass still
  applied turned it upside down. The correction is now only used where it
  is still needed.
- At the **Clear** end the glass is no longer blurred at all, and the page
  is darkened less behind the bar, so what passes behind it stays visible;
  only the rim bends it, like a lens.
- **Reduce transparency** now gives a fully solid bar. In 1.3.0 it was still
  partly see-through at the top.

### Guide: connect your home devices

- `CONNECT_HOME_DEVICES.md` (new, in this folder): Home Assistant on C1, the
  sockets and bulb through Smart Life, the Echos, the Apple TV, then a check
  of everything, with what to do when a step does not work.
- `SETUP_1.3.md` corrected: Home Assistant's Tuya setup first asks for the
  **User Code** from the Smart Life app (Me → ⚙ → Account and Security).

## New in 1.3.0

### External HDD meter (homeserver2)

- A USB drive mounted on a server gets its own meter as soon as HomeOps sees
  it, e.g. **External HDD** for `/mnt/hdd`: an extra LED column and panel on
  the server overview, a bar on the server card, and in **Storage**.
- When the drive is unplugged its meter says **Not connected**, never 0 %.
- **Storage → Meters** lets you choose which mount points get a meter and
  rename them.

### Liquid Glass, version 2

- The tab bar, sidebar and More page are now clear glass like iOS 27: the
  middle stays clear, the edge bends what is behind it like a lens, with a
  slight colour fringe.
- **Settings → Display → Liquid Glass**: a slider from **Clear** to
  **Tinted** (like the iOS 27 slider), and **Reduce transparency** for solid
  bars.
- Devices without Flutter's Impeller renderer (Android 9, so the Fire HD 10
  Plus) show frosted glass instead of the bending edge.

### Start page

- **Today** (greeting, weather, next rain, waiting reminders, next event,
  tasks due, scenes, Apple TV apps) and the **medicine log** come first on
  phones and in portrait, so the medicine log shows without scrolling; on
  wide screens they start the right-hand column.
- **Apps** are grouped by server and can be folded; an offline server's apps
  are dimmed, with **Wake up** when Wake-on-LAN is set up.

### Navigation

- Phone tab bar: **Overview · Home · Servers · Services · More** (Weather and
  Messages are in More). The sidebar on wide screens: Overview, Home,
  Weather, Messages, Servers, Services, Docker, Terminal, Files, Monitoring,
  Activity, Settings.
- A bell in every page's top bar shows waiting messages.

### Messages and reminders (personal companion)

- 13 ready rules, all editable and each can be turned off: Good morning
  (with today's weather, first event, medicines), Have a nice day (weekdays),
  **Have you taken your morning / night tablets?** (only when not logged yet),
  Remember to eat dinner, Take a break (every 2 h, weekdays), You have
  unfinished tasks, Your next calendar event is approaching (15 min before),
  Rain is expected soon, One of your servers is offline (after 10 min,
  several servers in one message), Your backup failed / did not run, a drive
  is full or not connected, Good night. Add your own in **Messages → Rules**.
- Every message has **Done**, **Snooze** (10 min by default) and **Skip**
  (or Dismiss), in the app and on the phone's notification.
- **Important** reminders (medicines, servers, backups) stay until you answer
  and ring again every 15 minutes, at most 8 times.
- **Quiet hours** (23:00–07:00 by default, the same on all devices):
  messages wait until they end.
- No repeats: each message exists once, also across your devices; rain is
  announced once per spell, a drive once a day.
- **History** of every message and what you did with it (kept 90 days).
- Notifications ring **on the phone** only (tablets and the PC show messages
  inside HomeOps; changeable per device). The lock screen hides medicine
  names. While HomeOps is closed the phone still gets the planned reminders;
  about every 30 minutes it also checks the weather and Calendar/Tasks.

### Weather

- **Weather** page: now, temperature and feels-like, rain in the next 2 hours
  in 15-minute steps (chance and millimetres), 24 hours, 7 days, sunrise and
  sunset, for each of your places (**Weather → Places**, typed in by you).
- **Rain is expected soon**: when the chance is 60 % or more within the next
  hour at your main place.
- Data by Open-Meteo.com (free for personal use), refreshed every 30
  minutes while HomeOps is open.

### Home: sockets, bulb, Echo (through Home Assistant)

- New **Home** page: scenes, your 4 sockets and the bulb, groups, the Echos
  and the Apple TV, through Home Assistant running in Docker on C1.
- **Real states only:** green = ON, red = OFF, grey hatched = unavailable or
  unknown. A tap shows "Switching…" until Home Assistant reports the
  device's new state; without it after 10 seconds: "Not confirmed – check the
  device". Nothing is shown as switched before that.
- **All sockets: 2 of 4 on** with On/Off for all, and your own groups.
- Per device: **Essential** (never switched off by scenes, groups or "All
  off") and **Ask before switching off**.
- Bulb: brightness and warm / cool / red.
- **Echo**: online / offline from a network check (Home Assistant's Ping),
  what is playing (title, artist, artwork, playing or paused, which Echo)
  from Home Assistant's Alexa Devices integration, and only the buttons it
  says that Echo supports (play/pause, previous, next, volume).
- HomeOps connects with the token of a non-admin Home Assistant user, over
  the home Wi-Fi or Tailscale (Tailscale preferred when both work). The
  token is in the device's secure storage and travels only inside the
  encrypted sync.

### Apple TV

- Shows whether it is reachable and which app is open.
- Quick buttons **Neptune**, **YouTube**, **Netflix** (only when the Apple TV
  reports them as installed) and **More apps**, on the Home page, in Today
  and in scenes. HomeOps wakes the Apple TV when needed and says "Neptune is
  open" only after the Apple TV reported it; otherwise "The Apple TV did not
  confirm (asleep or not reachable?)". No full remote in this release.

### Scenes

- **Good morning**: bulb warm 80 %, full colour, morning view (weather,
  today's events and tasks, medicines, servers).
- **Movie time**: bulb 20 % warm, your TV socket on (choose it once), Neptune
  on the Apple TV.
- **Good night** (asks first): bulb and sockets off (never essential ones),
  red night mode, night clock (dim red clock, tomorrow's weather, the first
  reminder of tomorrow; the screen stays on).
- **Away** (asks first): everything off except essential devices, then a
  status page of servers, backups, devices still on, Echo and Apple TV.
- Each step shows waiting / ✓ confirmed / ✗ not confirmed; the end result
  names the steps that did not complete. **Undo** for 30 seconds puts the
  devices and the colour mode back. Scenes can be changed (**Home settings →
  Scenes**) and also start from the Good morning / Good night messages.

### Google Calendar and Tasks (read only)

- **Settings → Accounts → Google Calendar and Tasks → Connect** (same Google account as
  sync): HomeOps reads your primary calendar for the next 3 days and your open
  tasks, every 15 minutes. Used by Today, the morning view and the event and
  task reminders. Nothing is changed in your calendar or tasks; what was read
  stays on the device.

### Backup checks

- New **Backups** tab on each server: **Find backups** lists services and
  timers with "backup" in their name and `backup-status.txt` files; you tick
  the ones to watch.
- States **OK**, **Running**, **Failed**, **Overdue** (did not start at its
  planned time), **Unknown**. HomeOps compares the schedule, the last run and
  the status file; an old status file alone is not a failure. Checked every
  30 minutes while the server is connected.
- Read only: no sudo, it never starts or changes a backup and never reads
  other files.

## Earlier changes

- **1.2.1**: Liquid Glass bars, Inter / SF Pro font, wide font only on
  metric panels.
- **1.2.0**: Play in VLC, Task Manager OG look, new start page, night and
  colour modes, medicine log, end-to-end encrypted Google Drive sync.
- **1.1.0**: Wake-on-LAN, container web pages, ARM-only APK.
- **1.0.1**: terminal typing fixes.

## Packages

| File | Platform |
|---|---|
| `HomeOps-Windows-1.3.1-Setup.exe` | Windows 10 (1809) / 11, x64. Per-user installer, no administrator rights needed |
| `HomeOps-Windows-1.3.1-portable.zip` | Windows 10 / 11, x64. Unzip and run `HomeOps.exe` |
| `HomeOps-Android.apk` | Android 7.0 and newer phones and tablets (ARM: arm64-v8a, armeabi-v7a) |
| `SETUP_1.3.md` | One-time setup: Google Calendar/Tasks, Home Assistant, Smart Life, Echo, Apple TV, backups |
| `homeassistant-docker-compose.yml` | Home Assistant for C1 (used in `SETUP_1.3.md`) |
| iOS | Not included: building requires a Mac with Xcode |

Checksums are in `SHA256SUMS.txt`, installation steps in `INSTALL.md`.

## Testing

Tested on 30 November 2026 on the development PC. Details in
`docs/TESTING.md` of the project.

- **Automated tests:** 297 tests, 295 passed, 0 failed, 2 skipped. The two
  skipped ones are glass pixel tests that need the Impeller renderer; run
  with `--enable-impeller` both passed, including a new one with the bar at
  the bottom of the screen. The tests include 44 against a local Ubuntu
  24.04 test server, Home Assistant against a stand-in, and new tests for
  the Settings tabs, sliding along the tab bar and the solid bar.
- **The glass fix, on the Android 11 emulator.** The emulator draws with
  OpenGL ES, like the devices where 1.3.0 went wrong. With the glass at
  **Clear**, a screenshot was taken, the page scrolled by about 400 pixels,
  and a second screenshot taken; then the average colour change (0 to 255)
  inside the bar was compared with the page just above it:
  - 1.3.0: bar **0**, page 17. The bar did not change at all: it showed an
    upside-down copy of the page title and the bell.
  - 1.3.1: bar **8.7**, page 10.7. The bar changes with what moves behind it.
  - 1.3.1 with **Reduce transparency**: bar **0**, page 10.4. The bar is solid.
- **Settings tabs:** all five tabs fit across the phone screen; each tab
  shows only its own settings.
- **Tab bar:** sliding from Overview to Servers opened Servers; touching and
  holding Overview, then sliding to Home (drifting upwards) opened Home; a
  tap still works.
- **Update:** 1.3.1 installed over 1.3.0 on the emulator and kept
  everything. The 1.3.0 checks ran again and passed: Home Assistant
  stand-in, switching with confirmation, Apple TV, scenes with Undo,
  messages, backups. No crash.
- **Windows:** built and packaged. It was **not started on this PC**: your
  own HomeOps is installed and open here, and a test copy would use your
  data and connect to your servers. The installer test was skipped for the
  same reason (it would replace your installation). The Windows code is
  covered by the automated tests.
- **APK:** signed with the HomeOps key (scheme v2, verified), versionCode
  7, ARM only (no x86_64 code), 50,991,569 bytes.
- **Not tested:** a real phone or tablet. Devices that draw with Vulkan
  instead of OpenGL ES were never affected; the fix changes only OpenGL ES
  devices like the one you saw the fault on. Also not tested: Android 9
  (the Android 9 emulator image no longer starts on this PC, so the Fire HD
  10 Plus is the first test), your servers, Home Assistant and devices,
  Google, and iOS.

## Android devices

The APK needs Android 7.0 or newer and contains 32-bit and 64-bit ARM code.
It does not need Google Play Services (also not for the Google sign-in,
which uses the browser), so it runs on Amazon Fire tablets.

| Device | Base system |
|---|---|
| Fire HD 10 Plus (11th gen, 2021) | Fire OS 7.3 (Android 9) |
| Fire Max 11 (13th gen, 2023) | Fire OS 8 (Android 11) |
| OnePlus 8 Pro | Android 10 to 13 |
| Redmi Note 8 | Android 9 to 11 (MIUI) |

## Known limitations

- The Windows files are not code-signed, so SmartScreen warns before the
  first start ("More info → Run anyway").
- No iOS build (needs a Mac and Xcode).
- Phone notifications: Android may deliver a planned reminder a few minutes
  late in deep sleep (HomeOps does not ask for the "exact alarm"
  permission). MIUI and OnePlus stop background work unless HomeOps is
  allowed (see `INSTALL.md`). Windows shows messages only inside HomeOps.
- Server-offline and backup messages come from the device that has HomeOps
  open; the closed phone checks only the weather and Calendar/Tasks.
- Home Assistant: the Alexa Devices integration uses Amazon's non-public
  interface (Amazon can change it); since Home Assistant 2026.11 Echos can
  look unavailable for a moment every few minutes (Amazon's rate limit). Home
  Assistant cannot tell whether a sleeping Apple TV is on. HomeMate devices
  must be moved to Smart Life to be read.
- Google Calendar: only the primary calendar. Sign-in every 7 days while the
  Google project is in testing mode.
- Privileged actions run as `sudo -- sh -c '…'`, so they need normal full
  sudo rights. All features of a server share one SSH connection (about 8
  terminals, log streams, transfers and video streams at the same time).
- On Android and iOS monitoring pauses while the app is in the background.
- Wake-on-LAN from outside the house needs another server in the same house
  that is on.
- Google sync: the sync passphrase cannot be recovered.

## Android signing certificate

`HomeOps-Android.apk` is signed (APK Signature Scheme v2) with:

```
CN=HomeOps, O=HomeOps (RSA 4096)
SHA-256: 5b:73:f0:9e:6c:e5:3c:3d:95:f4:ad:40:7c:86:e6:47:68:55:e8:68:d7:57:7e:3d:d4:e8:54:d0:4f:90:97:1a
```

Future updates must be signed with the same key. The keystore is on the
development PC in `%USERPROFILE%\homeops-signing\`; keep a backup of that
folder.

## Data and backups

- Windows: `%APPDATA%\HomeOps\HomeOps` (database and encrypted credential
  store). The credential store is encrypted for your Windows user.
- Android: app-private storage, excluded from Android backup.
- With sync on, an encrypted copy is in your Google Drive (hidden app
  folder, visible under Drive → Settings → Manage apps → HomeOps); delete it
  with **Settings → Accounts → Sync → Delete synced data**.
- Calendar events, tasks, weather forecasts and backup check results stay on
  each device and are not synced.
