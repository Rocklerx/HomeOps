# Installing HomeOps 1.3.1

Check a download against `SHA256SUMS.txt` first. In PowerShell:

```
Get-FileHash -Algorithm SHA256 .\HomeOps-Windows-1.3.1-Setup.exe
```

**Updating from 1.0.x, 1.1.x, 1.2.x or 1.3.0:** install 1.3.1 over it, as described
below. On Windows the installer replaces the old version; on Android the new
APK installs as an update (same signing key, higher version). Your servers,
history, stored credentials, medicines and sync settings are kept (the
database is upgraded automatically).

**New features that need a one-time setup** (Google Calendar and Tasks, the
smart home through Home Assistant, Echo, Apple TV, backup checks): see
`SETUP_1.3.md` in this folder; for the smart home there is also the click by
click guide `CONNECT_HOME_DEVICES.md`. Everything else works right after
updating.

## Windows 10 / 11 (64-bit)

### Installer (recommended)

1. Run `HomeOps-Windows-1.3.1-Setup.exe` (if HomeOps is open, the installer
   offers to close it). No administrator rights are needed;
   HomeOps installs for your user only, in
   `%LOCALAPPDATA%\Programs\HomeOps`.
2. The installer is not code-signed, so Windows SmartScreen may show
   "Windows protected your PC". Choose **More info → Run anyway**.
3. Start HomeOps from the Start menu.

To uninstall use **Settings → Apps → Installed apps → HomeOps → Uninstall**.
Your servers, history and stored credentials stay in
`%APPDATA%\HomeOps\HomeOps`; delete that folder to remove them as well.

### Portable

Unzip `HomeOps-Windows-1.3.1-portable.zip` anywhere and run
`HomeOps\HomeOps.exe`. Keep all files of the folder together. Data is stored
in the same `%APPDATA%\HomeOps\HomeOps` folder as the installed version.

## Android 7.0 or newer

1. Copy `HomeOps-Android.apk` to the phone (or download it there).
2. Open it. Android asks to allow installing apps from that source (your file
   manager or browser); allow it for this install.
3. Open HomeOps. **On the phone, allow notifications** when HomeOps asks
   (Android 13 and newer): reminders and messages ring there.

The APK is signed with the HomeOps release key, so later versions signed with
the same key install as updates. Google Play Protect may warn about an app
from an unknown developer; choose to install anyway.

With a PC you can also install over USB: `adb install -r HomeOps-Android.apk`
(needs USB debugging turned on in the device's developer options).

### Amazon Fire tablets (Fire HD 10 Plus, Fire Max 11)

1. Copy `HomeOps-Android.apk` to the tablet: connect it to a PC by USB and
   copy the file into the `Download` folder, or download it with the Silk
   browser.
2. Open the **Files** app, go to `Download` and tap the APK.
3. Fire OS asks to allow installs from that app (Files or Silk): turn on
   **Allow from this source** (Settings → Security & Privacy → Apps from
   Unknown Sources), go back and tap **Install**.

Tablets show messages inside HomeOps but do not ring (change it in
**Messages → Rules → Notifications on this device**).

### Xiaomi / Redmi (MIUI) and OnePlus

Open the APK from the file manager and allow installing from it when asked.
MIUI may run a security scan first; continue the installation afterwards.

So that reminders ring on time while HomeOps is closed:

- **Redmi (MIUI):** Settings → Apps → Manage apps → HomeOps →
  **Autostart: on**, and **Battery saver → No restrictions**.
- **OnePlus:** Settings → Battery → Battery optimisation → HomeOps →
  **Don't optimise**.

## Playing videos in VLC (since 1.2)

Install the free **VLC** player once:

- Fire tablets: Amazon Appstore → "VLC for Fire".
- OnePlus, Redmi: Google Play → "VLC for Android".
- Windows: videolan.org (HomeOps finds it automatically; without VLC the
  Windows Media Player app is used, which plays fewer formats).

Then in HomeOps open **Files**, go to a video or music file and tap it (or
⋮ → **Play in VLC / player**). HomeOps streams the file from the server
while you watch; keep HomeOps open in the background. On Android a
notification "HomeOps is streaming" has a **Stop** button.

## Sync between your devices with Google Drive (since 1.2)

Servers, passwords, SSH keys, approved host keys, web addresses, the
medicine log and, new in 1.3, weather places, message rules and messages,
quiet hours, watched backups, smart-home devices, groups, scenes and the
Home Assistant addresses and token are kept the same on all devices.
Everything is encrypted on the device with your **sync passphrase** before it
is stored in a hidden HomeOps folder in your Google Drive.

**First device** (for example the Windows PC):

1. **Settings → Accounts → Sync (Google Drive) → Sign in with Google.** The browser
   opens; choose your account. Google says the app is not verified (it is your
   own test project): choose **Continue**, and allow HomeOps to "see, create
   and delete its own configuration data in your Google Drive".
2. Back in HomeOps choose **Choose a sync passphrase**. Use at least 10
   characters, for example four random words. **Write it down**: it cannot be
   recovered, and every new device needs it once.
3. HomeOps syncs right away.

**Every other device:**

1. Install HomeOps 1.3.1, then **Settings → Accounts → Sync → Sign in with Google** with
   the same account (on Android the browser opens; after allowing, switch
   back to HomeOps).
2. **Enter sync passphrase.** The servers of the other devices appear,
   with their passwords. A server you had already added on this device is
   recognised and appears only once.

After that HomeOps syncs by itself: when it starts, when you come back to
it, a few seconds after a change and every 10 minutes. While the Google
project is in testing mode Google ends the sign-in after 7 days; HomeOps then
shows **Sign in with Google** again (one tap, no passphrase needed).

## Terminal keyboard tips (phones and tablets)

- Tap the terminal to show the keyboard.
- The bar above the keyboard has Esc, Tab, arrows, Home/End, PgUp/PgDn and
  a few symbols. **Ctrl** and **Alt** stay on for the next key, including a
  key typed on the keyboard: tap **Ctrl**, then **c** sends Ctrl+C.
- A Bluetooth or USB keyboard works as well (Ctrl, Alt and arrows included).

## iOS

No iOS build is included. Building it needs a Mac with Xcode and an Apple ID;
see `docs/BUILDING.md` in the project.

## First steps

1. **Add a server**: name, SSH user, address (LAN IP, host name or Tailscale
   MagicDNS name), and optionally more addresses.
2. Choose password or SSH key login. HomeOps can generate a key and install it
   on the server for you (see `docs/SERVER_SETUP.md`).
3. On the first connection compare the host key fingerprint with
   `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` on the server, then
   trust it.
4. For Docker and service control, see `docs/SERVER_SETUP.md` (docker group or
   sudo).
5. New in 1.3: **Weather → Places** to add your places; **Messages → Rules**
   for reminders and quiet hours; **Home** for the smart home (after the
   setup in `SETUP_1.3.md`).
