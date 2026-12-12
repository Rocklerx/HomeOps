# Installing HomeOps 1.8.0

**Download** the files on any device from
https://github.com/Rocklerx/HomeOps/releases (or the website
https://rocklerx.github.io/HomeOps/), or copy them from this folder.

Check a download against `SHA256SUMS.txt` first. In PowerShell:

```
Get-FileHash -Algorithm SHA256 .\HomeOps-Windows-1.8.0-Setup.exe
```

**Updating (from any version from 1.0.x up to 1.7.0):** install 1.8.0 over it, as described
below. On Windows the installer replaces the old version; on Android the new
APK installs as an update (same signing key, higher version). Your servers,
history, stored credentials, medicines and sync settings are kept (the
database is upgraded automatically).

**New in 1.8 and needs a one-time step** (notifications with sound, updates from inside HomeOps, the forgotten admin password, music downloads): see `SETUP_1.8.md` in this folder.

**New in 1.7 and needs a one-time step** (the Apple TV’s Bluetooth way with Reset, the app icon, the looks, HomeOps Web on your server): see `SETUP_1.7.md` in this folder.

**New in 1.6 and needs a one-time step** (the Apple Health check, the Apple TV’s Bluetooth way once more, users, music with Navidrome): see `SETUP_1.6.md` in this folder.

**New in 1.5 and needs a one-time step** (Google Calendar changes, the
iPhone's Google sign-in, Apple Health, the Apple TV's Bluetooth way): see
`SETUP_1.5.md` in this folder. The 1.3 setup (Google Calendar and Tasks, the
smart home through Home Assistant, Echo, Apple TV, backup checks) is in
`SETUP_1.3.md`; for the smart home there is also the click by click guide
`CONNECT_HOME_DEVICES.md`. Everything else works right after updating.

## Windows 10 / 11 (64-bit)

### Installer (recommended)

1. Run `HomeOps-Windows-1.8.0-Setup.exe` (if HomeOps is open, the installer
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

Unzip `HomeOps-Windows-1.8.0-portable.zip` anywhere and run
`HomeOps\HomeOps.exe`. Keep all files of the folder together. Data is stored
in the same `%APPDATA%\HomeOps\HomeOps` folder as the installed version.

## Android 7.0 or newer

1. Copy `HomeOps-Android-1.8.0.apk` to the phone (or download it there).
2. Open it. Android asks to allow installing apps from that source (your file
   manager or browser); allow it for this install.
3. Open HomeOps. **On the phone, allow notifications** when HomeOps asks
   (Android 13 and newer): reminders and messages ring there.

The APK is signed with the HomeOps release key, so later versions signed with
the same key install as updates. Google Play Protect may warn about an app
from an unknown developer; choose to install anyway.

With a PC you can also install over USB: `adb install -r HomeOps-Android-1.8.0.apk`
(needs USB debugging turned on in the device's developer options).

### Amazon Fire tablets (Fire HD 10 Plus, Fire Max 11)

1. Copy `HomeOps-Android-1.8.0.apk` to the tablet: connect it to a PC by USB and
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

1. Install HomeOps 1.8.0, then **Settings → Accounts → Sync → Sign in with Google** with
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

## iPhone (since 1.4.0)

Apple only lets apps from outside the App Store onto an iPhone when they are
signed with an Apple ID. GitHub builds `HomeOps-iOS-1.8.0-unsigned.ipa` for
free; you sign it once with your own free Apple ID. You need a Windows PC or
a Mac on which you may install programs (not the work laptop: it has no
administrator rights).

**Two iPhone files (since 1.5.0).** `HomeOps-iOS-1.8.0-unsigned.ipa` is the
normal one. `HomeOps-iOS-1.8.0-health-test.ipa` is the same app with the
Apple Health permission attached, for reading your sleep and the Health
app's Medications (experimental, see `SETUP_1.5.md`). Try the health-test
file first if you want Apple Health; if Sideloadly refuses it, or HomeOps
later says it may not use Apple Health, install the unsigned one instead
(over it; your data stays).

1. On that computer install Apple's **iTunes** and **iCloud** from
   apple.com (on Windows take the downloads from Apple's website, not the
   Microsoft Store versions), then **Sideloadly** from https://sideloadly.io.
2. Download `HomeOps-iOS-1.8.0-unsigned.ipa` from
   https://github.com/Rocklerx/HomeOps/releases.
3. Connect the iPhone with its cable, unlock it and tap **Trust**.
4. Open Sideloadly, drop the IPA onto it, enter your Apple ID (e-mail) and
   click **Start**. Sideloadly asks for your Apple ID password (and a code if
   two-factor sign-in is on); it signs the app for your iPhone and installs
   it.
5. On the iPhone: **Settings → General → VPN & Device Management**, tap
   your Apple ID and **Trust**. On iOS 16 and newer also turn on
   **Settings → Privacy & Security → Developer Mode** (the iPhone restarts
   and asks once more).
6. Open HomeOps and allow **Local Network** when it asks: that is how it
   reaches your servers at home.

**Every 7 days** (free Apple ID) the signature ends and HomeOps does not open
any more; your data stays. Connect the iPhone and click Start in Sideloadly
again, or turn on Sideloadly's automatic refresh (the computer must be on and
on the same Wi-Fi). A free Apple ID can have 3 such apps on a device.

**Google sync on the iPhone (new in 1.5.0):** Settings → Accounts → Sync →
Sign in with Google; the Google page opens inside HomeOps. Use the same
account and sync passphrase as on your other devices, and your servers,
medicines and smart-home settings come over.

On iPhone, reminders show inside HomeOps but do not ring, there is no
background check, and network discovery by mDNS is not available (add
servers by their address, or use Tailscale). Servers, terminal, files,
Docker, services, the smart home, scenes, weather, Google sync and the
calendar work as on Android.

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
