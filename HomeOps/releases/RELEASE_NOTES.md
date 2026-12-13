# HomeOps 1.8.0 (build 13)

Released 13 December 2026. Install it over any earlier version (1.0.x to
1.7.0); your servers, history, stored credentials, medicines, smart-home
devices, scenes, users and sync settings are kept. 1.8.0 is your list of 6
December (CarPlay left for later, as agreed). The one-time steps are in
`SETUP_1.8.md`.

## Fixed in 1.8.0

### Terminal: select all, copy, paste and the cursor

- **Select all** takes the whole history (it took only the screen), and is
  in the toolbar, the right-click menu and the menu after touch and hold or
  a double tap.
- **Copy** and **Paste** are HomeOps' own now: copied text has no padding
  spaces at the line ends; pasting several lines asks first, and line
  breaks arrive as Enter (Windows line breaks gave two Enters).
- Keys: Ctrl+Shift+A / C / V, Shift+Insert, Ctrl+Insert, and Cmd on
  Mac-style keyboards. Ctrl+C copies when text is selected and otherwise
  stops the running program, as in Windows Terminal.
- The cursor: a tap on the terminal now opens the keyboard again (the
  terminal library never passed the tap on, so after Back the keyboard
  stayed closed), and on the command line a tap moves the cursor there.
  On the iPhone, the space-bar trackpad moves the cursor.

### Notifications without sound, and none on the iPhone

- Android: new notification channels with sound and vibration (Android
  keeps a channel's sound setting for good; the old channels are deleted).
  Messages → Rules shows whether the phone rings, keeps HomeOps silent or
  blocks it, with **Send a test notification** and **Phone settings**.
- iPhone: notifications are set up now (they never were): permission is
  asked once; reminders at a set time come also while HomeOps is closed;
  the background check runs when iOS allows it.
- The background check on Android runs every 15 minutes (was 30).

### Music: a long pause kept the phone awake

- While paused, Android's music service kept the processor awake. After 15
  minutes of pause HomeOps now lets the system player go; Play continues
  where it was.

## New in 1.8.0

### Updates from inside HomeOps

- **Settings → About → Updates**: **Check for updates**, and a look once a
  day (a bar says when a new version is out).
- Android: download, then Android's own installer (the first time Android
  asks to allow HomeOps to install apps). Windows: download, HomeOps closes,
  the update installs by itself and HomeOps opens again. iPhone: the release
  page (Sideloadly installs it). HomeOps Web: updated on its server from the
  device that connected it; the new website must refuse visitors who are
  not signed in before its pages go in, otherwise it is stopped.
- Only files of the release's checksum list signed with the HomeOps release
  key are installed; anything else is deleted (`SHA256SUMS.txt.sig`).

### Settings search

- A search box at the top of Settings; a result opens its tab, scrolls the
  setting to the top and outlines it. It also finds settings on other pages
  (notifications, quiet hours, Home settings, users and the admin password,
  the music server and downloads, weather places).

### Forgot the admin password

- **Forgot password?** in the admin sign-in: the sync passphrase shows that
  it is you, then a new password. The other devices with sync and HomeOps
  Web get it by themselves. The website's sign-in page says where to do it.

### Music downloads

- Download an album, a playlist or a song; **Music → Downloaded** with the
  space used, **Remove all**, and Original or Smaller (192 kbit/s MP3).
  Downloads are HomeOps' data on the device (not the app's size), not in
  backups, and play without the music server.

### Sleep timer

- Full player → moon: 15, 30, 45, 60 or 90 minutes, or the end of this
  song. When the time is up, the song playing finishes, then the music
  stops.

### Home Assistant devices offline

- A new message rule, on by itself: a device of the Home page that Home
  Assistant reports as unavailable for 5 minutes gives a message (and a
  notification on a phone that rings); devices can be left out; optional
  "back online".

## Downloads

| File | For |
|---|---|
| `HomeOps-Windows-1.8.0-Setup.exe` | Windows 10/11, installer |
| `HomeOps-Windows-1.8.0-portable.zip` | Windows, without installing |
| `HomeOps-Android-1.8.0.apk` | Android phones and tablets (ARM) |
| `HomeOps-iOS-1.8.0-unsigned.ipa` | iPhone, with Sideloadly |
| `HomeOps-iOS-1.8.0-health-test.ipa` | iPhone, Apple Health test (needs a paid Apple account) |
| `HomeOps-Web-1.8.0-core`, `HomeOps-Web-1.8.0-site.tar.gz` | HomeOps Web on your server (the app puts them there) |
| `SHA256SUMS.txt`, `SHA256SUMS.txt.sig` | checksums, and their signature |

---


# HomeOps 1.7.0 (build 12)

Released 6 December 2026. Install it over any earlier version (1.0.x to
1.6.0); your servers, history, stored credentials, medicines, smart-home
devices, scenes, users and sync settings are kept. 1.7.0 is your list of 5
December. The one-time steps are in `SETUP_1.7.md`.

## Fixed in 1.7.0

### Apple TV: the Bluetooth way

- Why a new way was not saved and the old one stayed: HomeOps refused a way
  of more than 30 steps without saying so. A way can now have up to 80
  steps, and if one cannot be saved, the message says why.
- **Home** is recorded now (and Top menu).
- **Reset** (it asks first) deletes the recorded way, on all your devices.
- Playing the way back waits 1 second after every OK, Home and Back, so no
  press is lost while the Apple TV is still animating.

### Music stopped after each song

- The phone's own player now holds the whole list, so the next song starts
  by itself, also with the screen locked or HomeOps in the background.
  Played songs are still reported to Navidrome.
- Changing Up Next (add, remove, move, shuffle) no longer interrupts the
  song that is playing.

### Calendar: a new event late in the evening

- An event added on today's page after 23:00 started at midnight, on the
  next day. It now starts at 23:00 on the day you chose (found by the
  release tests, which ran at 23:04).

## New in 1.7.0

### Music controls outside HomeOps

- Lock screen, notification panel, Control Center (iPhone) and headphone
  buttons: play, pause, next, previous and the progress bar, as in other
  music apps. The volume is the phone's own (its buttons and slider).

### Speakers: the system's own picker

- The speaker button opens the picker the phone has for every music app:
  AirPlay and Bluetooth on the iPhone, the output switcher on Android 11
  and later (the Bluetooth settings on older Android), the sound settings
  on Windows. The Home Assistant speaker list and "Echo by Bluetooth" are
  removed for now; pair an Echo like any Bluetooth speaker.

### Ten app icons

- **Settings → Display → App icon**: Classic, Midnight, Glass, Sunset,
  Aurora, Forest, Terminal, Light, Dark, Gold, all with the HomeOps house
  and pulse mark. Android and iPhone; each device keeps its own. Some
  Android home screens take the icon off once while it changes: add
  HomeOps again from the app list.

### More looks

- **Settings → Display → Look**: Neon (the look so far, unchanged),
  Midnight, Graphite, Black (for OLED screens), Ocean, Sunset, Forest,
  Lavender and Rose, each in a dark and a light version, and **Soft light
  behind the pages**. The colour modes work on top of every look.

### HomeOps Web: the app itself in any browser

- The real HomeOps, built for browsers: the same pages, with the phone
  layout on a phone, the tablet layout on a tablet and the desktop layout
  on a computer.
- A small core on one of your servers (C1) serves it. Every page and file
  needs a sign-in with the HomeOps **admin** user name and password; five
  wrong passwords pause the sign-in. The core listens only on the server
  itself and Tailscale Serve brings it to your own devices in your tailnet
  over HTTPS; never use Tailscale Funnel for it.
- The browser keeps no data: it gets everything through your encrypted
  sync, like a new phone. The core reaches your servers (SSH stays
  encrypted end to end), Home Assistant and Navidrome for the browser, but
  only the addresses the app sent it.
- **Settings → Accounts → HomeOps Web → Connect** sends the core its
  settings over the app's own SSH connection, and again by itself after
  changes; **Disconnect** closes the website.
- In the browser, files download one by one (folders in the apps); playing
  a file in VLC, Wake-on-LAN without a relay server, the network scan, the
  app icon, notifications while the page is closed and Apple Health stay in
  the apps.
- The 1.6 HomeOps Web (served by the Windows app) is removed.

### Apple Health: the reason, confirmed

- Apple gives the Apple Health permission only to apps signed with a paid
  Apple Developer account. Sideloadly signs HomeOps with your free Apple
  ID, which cannot include it; HomeOps now says so in plain words. A free
  way (an iPhone Shortcuts automation that sends your sleep to HomeOps) is
  possible and waits for your OK.

## Not tried for 1.7.0

- The real Apple TV, phones, Echo, Navidrome and Home Assistant: tested
  with stand-ins, the WSL test lab and the Android emulator.
- HomeOps Web through Tailscale Serve: the core runs on C1 and was checked
  there on 127.0.0.1 with a stand-in sign-in; the share needs your one
  `sudo tailscale serve` command, and your data needs your **Connect**.

# HomeOps 1.6.0 (build 11)

Released 2 December 2026. Install it over any earlier version (1.0.x to
1.5.1); your servers, history, stored credentials, medicines, smart-home
devices, scenes and sync settings are kept. 1.6.0 is your list of 1 and 2
December. The one-time steps are in `SETUP_1.6.md`.

## Fixed in 1.6.0

### Apple Health said the file was installed without the permission

- 1.5.1 decided this from the wrong place. HomeOps now reads the
  permissions of the copy that is really installed (its own code
  signature) and says what it found: **Checked on this iPhone: …**.
- The likely reason for your message: Sideloadly with a free Apple ID
  signs the `-health-test` file **without** the Apple Health permission,
  even though it is the right file. The line now shows whether that
  happened.
- **Connect** is no longer blocked: **Try Connect anyway** asks Apple
  Health itself. If the permission is missing, iOS answers with an error;
  HomeOps does not close.

### Apple TV: "Record the way" did too much

- Before you record, HomeOps now does only your two steps: it opens
  Settings and moves to the top. Nothing else (no Back presses, no second
  start, so no closing of Settings and no screen saver). You record every
  other step yourself, Back included; the **Bluetooth** button then does
  exactly that. Record the way once again after updating.

### Medicines

- A dose shows on the start page only from its time: morning from
  **06:00**, night from **19:00** (changeable, synced), until it is logged.
- A logged dose disappears after about 4 seconds; with nothing due the
  medicine row is gone. The history is in **More → Medicines**.
- The medicine day ends at **2:00 AM**, not at midnight: a dose after
  midnight counts for the evening before, and the night reminder stays
  until 2:00 AM.

### The night clock showed the tab bar

- The red night clock now opens above everything: no tab bar (portrait)
  and no sidebar (landscape). The **×** closes it.

### Google Tasks

- The Calendar page has a **Tasks** card: overdue, today, later and
  without a date, with a link to Google Tasks to tick them off (HomeOps
  reads them). The chosen day's tasks show under its events.
- A task reminder now opens the tasks, not the calendar.

### Tab bar: the softening around the icons

- The softening now hugs each icon and its label, and leaves the selected
  tab out; the large box around the other icons is gone.

### The message bar at the bottom stayed

- A new message shown at the bottom of the screen (for example "Have you
  taken your morning tablets? · Open") stayed there until it was closed,
  over the bottom of the page. It now goes away by itself after 5 seconds
  (10 for important ones); the message itself stays under the bell. The
  same for the "downloaded" bar in Files.

### Landscape: the sidebar's background

- The coloured light behind the sidebar is gone; it sits on the plain page
  like the tab bar in portrait.

### Colour modes: backgrounds turned the colour too

- Dark mode: only text and icons take the colour; backgrounds stay black.
  Light mode: white stays white, text takes the colour. **Full colour**
  dark is unchanged; **Full colour** light has a little more colour on
  the cards.

## New in 1.6.0

### Your order for the tab bar and the pages

- **Settings → Layout** (or the picture → **Arrange pages**): the order of
  the tab bar, More and the sidebar, how many sit in the phone's tab bar
  (2 to 5), and the order of the start page's and the Home page's parts
  (scenes, devices, groups, Echo, Apple TV). Parts can be hidden. Synced.

### Users: you, your wife and guests

- Your round picture is where **Add server** was (Add server is in its
  menu and on the Servers page). The menu: switch user, users, add server,
  arrange pages, settings, log out.
- You are the admin and may do everything; you sign in with a user name
  and a password (only a salted hash is kept). You add users and tick what
  each may see and do; **Guest (as you described)** is exactly your list.
- A user sees only what they may: pages they may not open are not even
  built, apps are seen but not opened, servers are seen but not opened,
  and your Google data, medicines and messages stay yours (notifications
  stop on a device while someone else uses it). Back to you needs your
  password.

### Music with your Navidrome

- **Music** (first in More; move it into the tab bar in Layout): Listen
  Now (recently added, recently played, most played, discover, Shuffle
  all), Albums, Artists, Playlists, Favourites and search.
- An Apple Music style player: the bar above the tab bar, and the full
  player with the cover over its own colours, the time line, previous,
  play, next, shuffle, repeat, volume, Up Next (move or swipe songs
  away), and the heart. Plays in the background. Navidrome learns what was
  played.
- **Speaker:** this device; the Apple TV and other speakers in Home
  Assistant (they play the song themselves; Home Assistant must reach
  your Navidrome); an **Echo** by Bluetooth from the phone (Echos cannot
  play a song link). See `SETUP_1.6.md`.

### HomeOps Web (like WhatsApp Web)

- The start page, Home, Music and the medicine log in a browser. A HomeOps
  on a Windows PC that stays on serves the page and does the work.
- Private: off until you switch it on; it listens on that PC only and you
  share it with your own tailnet through Tailscale Serve. Only the
  Tailscale logins you list get in, each as a HomeOps user with that
  user's permissions. Nothing is open to the internet. See `SETUP_1.6.md`.

## Not tried here

These need your devices and could only be tried with stand-ins: Apple
Health on your iPhone, the recording on your Apple TV, your Navidrome
(the music was tried with a stand-in server, also on an Android
emulator), the Apple TV and the Echo as speakers, and HomeOps Web through
a real Tailscale Serve.

## Packages (1.6.0)

| File | Platform |
|---|---|
| `HomeOps-Windows-1.6.0-Setup.exe` | Windows 10 (1809) / 11, x64. Per-user installer, no administrator rights needed |
| `HomeOps-Windows-1.6.0-portable.zip` | Windows 10 / 11, x64. Unzip and run `HomeOps.exe` |
| `HomeOps-Android-1.6.0.apk` | Android 7.0 and newer phones and tablets (ARM: arm64-v8a, armeabi-v7a) |
| `HomeOps-iOS-1.6.0-unsigned.ipa` | iPhone, iOS 15 or newer. Unsigned: sign and install it with your own Apple ID (Sideloadly) |
| `HomeOps-iOS-1.6.0-health-test.ipa` | The same iPhone app with the Apple Health permission (experimental) |
| `SETUP_1.6.md`, `SETUP_1.5.md`, `SETUP_1.3.md`, `CONNECT_HOME_DEVICES.md`, `homeassistant-docker-compose.yml` | One-time setup guides (`SETUP_1.6.md` is new) |

## Testing (1.6.0)

- **423 automated tests** on the development PC: 415 passed, 8 skipped
  (the glass pixel tests, which pass with the Impeller renderer). 68 of
  them are new for this list: the Apple Health check, the Apple TV
  recording, the medicine day, layout, users, music (with a stand-in
  Navidrome that checks the sign-in token) and HomeOps Web. 49 of them run
  against a local Linux test lab.
- **On an Android 11 emulator** (the same code, built for the emulator),
  through the app's screens: the medicines shown by time and gone 4 s after
  logging, a past day from More → Medicines; the Apple TV recording against
  a stand-in Home Assistant that reports nothing, like your Apple TV
  (Settings opened once, Up ×12 once, no Back), the way saved and sent by
  the Bluetooth button; the night clock without the tab bar; the Tasks
  card; Music moved into the tab bar; the music player with a stand-in
  Navidrome that plays a real tone (songs one after another, played songs
  reported); the admin, a guest with your guest list, and back to the
  admin with the password. No crash; the few steps that did not pass were
  faults of the test scripts (details in `docs/TESTING.md`).
- Found and fixed while testing: the message bar that never closed;
  More → Medicines opening below the More page; the full music player
  showing the page behind it on some graphics chips; a cancelled download
  that could be reported as failed on Windows.
- **iPhone:** both files built on a Mac by GitHub; their checksums match.
  Not tried on an iPhone here.

---

# HomeOps 1.5.1 (build 10)

Released 1 December 2026. Install it over any earlier version (1.0.x to
1.5.0); your servers, history, stored credentials, medicines, smart-home
devices, scenes and sync settings are kept. 1.5.1 is what you found when
you tried 1.5.0 on 1 December.

## Fixed in 1.5.1

### Apple Health: "Connect" closed HomeOps

- HomeOps now checks first whether the installed copy has the Apple Health
  permission (the `-health-test` file has it, the `-unsigned` one does not).
  Without it, Settings → Accounts → Apple Health says so and does not call
  Apple Health at all.
- **Connect** asks in two steps, each on its own: first your sleep, then
  (iOS 26) which medications HomeOps may read. The medication type is no
  longer put into the normal permission request (Apple shares medications
  one by one), and both requests start on the iPhone's main thread. If the
  medications step fails, the sleep still works.
- If HomeOps should still close during one of these steps, it remembers
  which one: the next start says where it stopped and does not do it again
  by itself (medications are then left out; **Try medications again** is
  there for when you want it).
- This part still could not be tried on a real iPhone here.

### Apple TV: opening apps and the Bluetooth way said "error"

- The reason: your Apple TV (through Home Assistant) names only the app
  that last **played** something, not the app on the screen. In 1.5.0 the
  old name "Neptune" looked like "Neptune is already open", so HomeOps did
  not send anything (the TV stayed on the Home screen); YouTube opened but
  was never named, so HomeOps said it could not be opened.
- Now an app is always sent. When the Apple TV names it, the line says
  **✓ … is open (the Apple TV confirmed)**; when it cannot tell, the line
  says **→ Opening YouTube: sent, the Apple TV accepted it** in blue, not an
  error. An error appears only when Home Assistant refuses or cannot reach
  the Apple TV.
- The card names an app only while it plays or is paused ("Neptune
  playing"); otherwise it says "on" or "asleep".
- **Record the way** and the **Bluetooth** button no longer wait for the
  Apple TV to report Settings (it never does). HomeOps opens Settings,
  presses Back a few times so Settings leaves the page it was left on,
  opens it again on its list and goes to the first row; then you record (or
  it replays) the way. While recording you see the TV: if it is not on the
  first row of the Settings list, get there with Back and the arrows and tap
  **Start here**.

### "Today": the friendly messages are the greeting

- **Good morning**, **Have a nice day**, **Remember to eat dinner** and
  **Good night** are no longer notifications or messages. At their time
  the greeting of "Today" shows them in place of "Good afternoon" and the
  like, for up to three hours (or until the next one), with what the day
  brings below the date (weather, first event, medicines still to take).
- **Take a break** is gone.
- Your times, days and texts of these messages stay. Messages → Rules shows
  them as "Greeting in Today (no notification)"; any message at set times
  can be made a greeting there (**Show in the greeting**).
- If Good morning or Good night was set to run its scene by itself, that
  stays, as a scene time of its own. Medicine reminders, rain, servers,
  backups, drives, calendar events and tasks still notify as before.

## Packages (1.5.1)

| File | Platform |
|---|---|
| `HomeOps-Windows-1.5.1-Setup.exe` | Windows 10 (1809) / 11, x64. Per-user installer, no administrator rights needed |
| `HomeOps-Windows-1.5.1-portable.zip` | Windows 10 / 11, x64. Unzip and run `HomeOps.exe` |
| `HomeOps-Android-1.5.1.apk` | Android 7.0 and newer phones and tablets (ARM: arm64-v8a, armeabi-v7a) |
| `HomeOps-iOS-1.5.1-unsigned.ipa` | iPhone, iOS 15 or newer. Unsigned: sign and install it with your own Apple ID (Sideloadly) |
| `HomeOps-iOS-1.5.1-health-test.ipa` | The same iPhone app with the Apple Health permission (experimental) |
| `SETUP_1.5.md`, `SETUP_1.3.md`, `CONNECT_HOME_DEVICES.md`, `homeassistant-docker-compose.yml` | One-time setup guides (unchanged except, in `SETUP_1.5.md`, the Apple TV and Apple Health steps and the new section 6 on greetings) |

## Testing (1.5.1)

Tested on 1 December 2026 on the development PC. Details in
`docs/TESTING.md` of the project.

- **Automated tests:** 358 tests, 351 passed, 0 failed, 7 skipped (the
  glass pixel tests that need the Impeller renderer; with
  `--enable-impeller` all seven passed). The new tests use a stand-in
  Home Assistant that can behave like your Apple TV (it does not report
  an app that only opened, nor Settings): an app is "sent", never "could
  not be opened"; Neptune is sent although an old app name is still
  shown; an app the Apple TV does not have is not sent; the Bluetooth way
  with its Back presses ends on the Bluetooth page of the stand-in TV.
  Apple Health: the two steps, a copy without the Health permission that
  never calls Apple Health, and a start after HomeOps closed in a step.
  The greetings: their three hours in "Today", your times and texts kept
  from 1.5.0, an automatic Good night scene kept, no Take a break.
- **Android 11 emulator** (the same stand-in, restarted to behave like
  your Apple TV): no Take a break; Messages → Rules shows Good morning,
  Have a nice day, Remember to eat dinner and Good night as greetings;
  at 8:02 PM "Today" greeted with "Remember to eat dinner"; YouTube and
  Neptune said "→ Opening …: sent" in blue, with no error; Record the way
  started recording although Settings is never reported, and the
  **Bluetooth** button sent the recorded way; the 1.3, 1.4.0 and 1.5.0
  checks again. No HomeOps crash.
- **Windows:** built and packaged. It was **not started on this PC**: your
  own HomeOps is installed and in use here. The installer test was skipped
  for the same reason.
- **APK:** signed with the HomeOps key (scheme v2, verified), versionCode
  10, ARM only (no x86_64 code).
- **iPhone:** built by GitHub Actions on a Mac (macOS 26, Xcode 26.6,
  Flutter 3.50.1, an Intel Mac as for 1.5.0); both IPAs' SHA-256 checked
  against the ones computed on the Mac; the `-health-test` IPA carries the
  HealthKit permission (checked in the build log). **Not tested on an
  iPhone** (none available here).
- **Not tested:** your Apple TV (whether Settings is back on its list
  after the Back presses, and the screen saver), Apple Health on your
  iPhone (the closing could not be reproduced here), a real phone or
  tablet.

---


# HomeOps 1.5.0 (build 9)

Released 1 December 2026. Install it over any earlier version (1.0.x to
1.4.0); your servers, history, stored credentials, medicines, smart-home
devices, scenes and sync settings are kept.

HomeOps manages your Linux homelab servers directly over SSH and SFTP, on the
LAN or through Tailscale, and your smart home through your own Home
Assistant. There is no HomeOps server, and nothing is installed on your
servers. 1.5.0 is the list you sent on the evening of 30 November after
trying 1.4.0. A few things need a one-time step from you: see
**`SETUP_1.5.md`** (Google Calendar changes, the iPhone sign-in, Apple
Health, the Apple TV's Bluetooth way).

## New in 1.5.0

### Mount the external drive from HomeOps

- When a drive is listed in the server's own `/etc/fstab` but not mounted
  (as happened on homeserver2), HomeOps offers **Mount**: on the "… is not
  connected" message, on the server's card on the Servers page, and on the
  drive's panel in the server's Overview.
- What it does is what you did by hand: it reads the server's fstab line
  for that mount point, checks that the drive is plugged in (its UUID is
  there), runs `mount <mount point>` with your sudo, and then checks that
  **the drive from fstab** is what got mounted (and shows its size). The
  button says **Mounting…** while it works, then **Mounted and checked**,
  or why not (**Not detected** → plug it in and press **Check again**;
  **Retry mount**; something else mounted there; not in fstab), with the
  server's own words under **Details**.
- HomeOps never repairs or formats a drive (no ntfsfix, fsck or mkfs), never
  mounts a drive that is not in fstab, and only one mount runs at a time
  (also from two devices). If the drive "was not closed properly" (NTFS),
  it tells you what to do instead.
- After mounting it lists the containers that were running without the
  drive (for example Nextcloud) and offers **Restart them**.
- **Why?** shows the system's own messages about the drive since the last
  boot (its mount unit, and the kernel's USB and disk lines), so you can
  see when and why it went away.
- **Safely unmount** (for unplugging): only when no program and no running
  container uses the drive; nothing is ever forced.
- Nothing to set up and nothing installed on the server; sudo must be on for
  that server in HomeOps (as for starting services).

### Apple TV: now playing, volume, a remote, and one tap to Bluetooth

- The Apple TV card shows **what is playing**, like the Echo card: picture,
  title, series with season and episode (or artist), the app, and how far
  it is. Play / pause, previous / next and back / forward 10 seconds.
- **Volume**: a slider when the Apple TV reports its volume (with a
  HomePod), otherwise **−** and **+**, which work when the Apple TV controls
  your TV or sound bar (HDMI-CEC).
- **Remote**: arrows and OK (hold OK for the long press; hold an arrow to
  scroll fast), Back, TV, Control Center, play / pause, skipping, top menu,
  volume and power.
- **Bluetooth shortcut** for your sound bar: record the way once (Remote →
  "Record the way": HomeOps opens Settings at the top, you go to Remotes and
  Devices → Bluetooth with the HomeOps remote, Save). From then on one tap
  on **Bluetooth** (on the Apple TV card and in "Today") wakes the Apple TV,
  opens Settings at the top and follows your way there. It is recorded
  rather than built in because the order of the Settings list changes
  between tvOS versions; record it again after a tvOS update if it ends up
  in the wrong place.
- The card says **asleep** while the Apple TV sleeps, even when it still
  reports the last app it had open.

### Calendar: events on the month, and adding them

- The calendar in "Today" now opens a **Calendar page**: the month with a
  **dot on every day that has events** (up to three dots), and the events
  of the day you tap with their details (time, place, notes). Swipe or use
  the arrows for other months.
- **Add, change and delete** events right there; they are saved in your
  Google Calendar (primary calendar), so the Google Calendar app and your
  other devices show them. Changing an event only touches title, time,
  place and notes (guests and reminders stay); for a repeating event, only
  that occurrence changes.
- This needs one new Google permission: press **Allow changes** on the
  Calendar page (or in Settings → Accounts) once on each device, after the
  one-time Google Cloud step in `SETUP_1.5.md`. Until then the calendar
  still shows your events.

### A calmer Messages page

- Messages opens only from the **bell** (no longer in the menu), with a back
  arrow to where you came from.
- On top: what needs you. **Swipe a message sideways** to dismiss it (an
  important one is skipped), with **Undo** for a few seconds.
- **Upcoming today** and **History** are folded away; tap to open. The
  history has two drop-downs (which kind of message; today, 7, 30 or 90
  days) and is grouped by day.

### Navigation

- Phone tabs: **Overview · Home · Servers · Files · More**. In More and in
  the sidebar: Terminal, Monitoring, Docker, Activity, then Services and
  Settings.
- **Weather** opens from the weather line in "Today", **Calendar** from the
  calendar, **Messages** from the bell; each has a back arrow.

### Start page

- **Recent activity** left the start page (it is on the Activity page).
- The **servers' lines** show small LED meters for **CPU, RAM, disk and
  temperature** next to the numbers.
- The **medicine log** is one small row of chips inside "Today" (tap when
  taken, tap again to undo). Its own card appears only if you turn "Today"
  off.
- The clock's **second hand sweeps smoothly** instead of ticking.

### Medicine log: past days

- In the medicine history (the calendar button on the medicine row) tap a
  day, or **Another day** (up to two years back), to tick what was taken
  and set the time. A new tick uses the time of that dose's reminder.

### 12-hour clock

- All times are on the 12-hour clock ("9:30 PM"): reminders, rules, quiet
  hours, the night clock, the weather, the backups, the history. The time
  pickers too. **Settings → Display → 24-hour clock** switches back.

### Softer glass

- On **Clear** glass the softening behind the tab labels is lighter and
  smooth (no steps), and the floating status line above the tab bar now
  gets the same softening behind its text.

### iPhone: Google sync and Calendar

- The iPhone app now has the Google sign-in, so it uses the **same encrypted
  Google Drive sync** as your other devices: your servers, medicines,
  rules, scenes and smart-home settings come over, and what you enter on
  the iPhone reaches the others. The sign-in page opens inside HomeOps.
  (In 1.4.0 the iPhone build had no Google settings: they were not on
  GitHub yet.)

### Apple Health (experimental, iPhone)

- **Settings → Accounts → Apple Health → Connect** (on the iPhone) lets
  HomeOps **read** your sleep and the doses you log in the Health app's
  **Medications** (iOS 26). HomeOps never writes to Health.
- Doses you mark as taken in Health go into HomeOps' medicine log once you
  link each Health medicine to a HomeOps medicine (or add it as a new one).
  Before 3 PM counts as morning, later as night. Your own HomeOps entries
  are never changed.
- **Sleep**: last night in "Today" (time asleep, from – to, and the stages
  when you wear an Apple Watch), and a Sleep page with the stages and the
  last 14 nights. Nights and doses reach your other devices with the sync.
- This could not be tried on a real iPhone here. Apple Health needs a
  permission that the sideloading tool must keep, so there are **two iPhone
  files**: `-unsigned.ipa` (as before, always installs) and
  `-health-test.ipa` (carries the Health permission). If the second one
  does not install or Health says it may not be used, keep the first one;
  everything else is the same.

## Packages (1.5.0)

| File | Platform |
|---|---|
| `HomeOps-Windows-1.5.0-Setup.exe` | Windows 10 (1809) / 11, x64. Per-user installer, no administrator rights needed |
| `HomeOps-Windows-1.5.0-portable.zip` | Windows 10 / 11, x64. Unzip and run `HomeOps.exe` |
| `HomeOps-Android-1.5.0.apk` | Android 7.0 and newer phones and tablets (ARM: arm64-v8a, armeabi-v7a) |
| `HomeOps-iOS-1.5.0-unsigned.ipa` | iPhone, iOS 15 or newer. Unsigned: sign and install it with your own Apple ID (Sideloadly) |
| `HomeOps-iOS-1.5.0-health-test.ipa` | The same iPhone app with the Apple Health permission (experimental, see "Apple Health" above) |
| `SETUP_1.5.md` | One-time steps for 1.5.0: Google Calendar changes, the iPhone, Apple Health, the Apple TV's Bluetooth way, the Mount button |
| `SETUP_1.3.md` | One-time setup: Google Calendar/Tasks, Home Assistant, Smart Life, Echo, Apple TV, backups |
| `CONNECT_HOME_DEVICES.md` | Click-by-click guide for the smart home |
| `homeassistant-docker-compose.yml` | Home Assistant for C1 (used in `SETUP_1.3.md`) |

All of them are also on https://github.com/Rocklerx/HomeOps/releases.
Checksums are in `SHA256SUMS.txt`, installation steps in `INSTALL.md`.

## Testing (1.5.0)

Tested on 30 November and 1 December 2026 on the development PC. Details in
`docs/TESTING.md` of the project.

- **Automated tests:** 350 tests, 343 passed, 0 failed, 7 skipped. The seven
  skipped ones are glass pixel tests that need the Impeller renderer; run
  with `--enable-impeller` all seven passed, including two new ones: the
  softening behind the tab labels is smooth, and the status line is
  softened behind its text only. New tests cover the Mount button against
  the local Ubuntu test server (a small image file listed in its own
  `/etc/fstab` stands in for the drive: mount and check, "Already mounted",
  refused while a program uses it, unmounted once free, a drive that is not
  plugged in, a mount point that is not in fstab, one run at a time, and
  "Why?"), the Apple TV remote, volume and Bluetooth way, the calendar
  with adding, changing and deleting events, the Messages page with swipe
  and Undo, Apple Health with a stand-in for the iPhone side, and the
  12-hour clock.
- **Found and fixed while testing:** the drive check did not show the
  "approve this server's key" prompt at a server's first connection;
  **Safely unmount** did not see programs using the drive (the check tool,
  `fuser`, stopped at an option HomeOps gave it; nothing was ever forced,
  the system just answered "target is busy"); the Apple TV card could
  name the last app while the Apple TV was asleep.
- **Android 11 emulator:** the new tab order; the start page without
  recent activity, with the medicine row, 12-hour times and the server
  meters; Messages from the bell with a back arrow and the folded
  sections; the Calendar and Weather pages from "Today"; a medicine logged
  in "Today" and a past day filled in; the Apple TV's now playing, volume,
  remote, recording the Bluetooth way and the one-tap **Bluetooth** button
  (against a stand-in Home Assistant); the 1.3 and 1.4.0 checks again
  (switching with confirmation, scenes with Undo, the Apple TV power
  button, the bulb's colours, scene times). No HomeOps crash.
- **Windows:** built and packaged. It was **not started on this PC**: your
  own HomeOps is installed and in use here. The installer test was skipped
  for the same reason. The Windows code is covered by the automated tests.
- **APK:** signed with the HomeOps key (scheme v2, verified), versionCode
  9, ARM only (no x86_64 code).
- **iPhone:** built by GitHub Actions on a Mac (macOS 26, Xcode 26.6,
  Flutter 3.50.1; an Intel Mac, because no Apple-silicon Mac was free
  overnight); both IPAs' SHA-256 checked against the ones computed on the
  Mac; the `-health-test` IPA carries the HealthKit permission (checked in
  the build log). **Not tested on an iPhone** (none available here).
- **Not tested:** your drive on homeserver2 (the Mount button ran against
  the test server only), your Apple TV (remote, volume, the Bluetooth
  way), changes in your real Google Calendar, Apple Health and the Google
  sign-in on a real iPhone, a real phone or tablet, Android 9 (Fire HD 10
  Plus).

---


# HomeOps 1.4.0 (build 8)

Released 30 November 2026. Install it over any earlier version (1.0.x to
1.3.1); your servers, history, stored credentials, medicines, smart-home
devices, scenes and sync settings are kept.

HomeOps manages your Linux homelab servers directly over SSH and SFTP, on the
LAN or through Tailscale, and your smart home through your own Home
Assistant. There is no HomeOps server, and nothing is installed on your
servers. 1.4.0 is the list you left before going to sleep on 30 November;
1.3.1 and 1.3.0 are described further down.

Downloads, the website and the source code are now on GitHub:
**https://github.com/Rocklerx/HomeOps** (releases) and
**https://rocklerx.github.io/HomeOps/** (website, with the install steps).
For the first time there is an **iPhone** version (unsigned; you sign it
with your own free Apple ID, see `INSTALL.md`).

Some features need a one-time setup with your accounts (Google Calendar and
Tasks, Home Assistant on C1, Smart Life, Alexa, the Apple TV, backups):
step by step in `SETUP_1.3.md`, and for the smart home click by click in
`CONNECT_HOME_DEVICES.md`. Everything else works right after updating.

## New in 1.4.0

### Readable tab bar on clear glass

- With the glass at **Clear**, the page behind each icon and label of the
  phone's tab bar is now softened a little (a small blur with a soft edge,
  and a slight darkening; lightening in the light theme). Between the
  labels the glass stays fully clear, so the bar still shows exactly what
  passes behind it.
- The softening fades out as you move the slider towards **Tinted** (where
  the whole bar is frosted anyway), and is not used with **Reduce
  transparency**.

### Apple TV on / off

- The Apple TV card on the Home page (and the Apple TV buttons in "Today")
  has a **power button**: green when the Apple TV reports it is on, grey
  when it is asleep. HomeOps asks Home Assistant to wake it or put it to
  sleep; if the Apple TV does not report its new state, HomeOps also tries
  the remote's wake / sleep command. It says **"Asleep (the Apple TV
  confirmed)"** only when the Apple TV reported it, otherwise "Sent; the
  Apple TV did not report that it is asleep".
- Scenes can switch the Apple TV on or off too (step "Switch devices on or
  off" → Apple TV).

### More colours for the bulb, and your own

- The bulb's sheet (the ⚙ button on its tile) now has **Whites** from
  candle light to cool daylight (only those your bulb can show), twelve
  **Colours**, and **My colours**: tap **+**, pick a colour or a white, and
  it is saved for all your devices. Touch and hold one of your colours to
  remove it.
- Scene steps for lights offer the same whites, colours and your own
  colours, plus **Other colour…**.

### A calmer start page, with a clock and a calendar

- **Clock and calendar** in the style of Apple's widgets, inside the
  "Today" card where the date used to be, so they take hardly any space.
  The clock has a ticking second hand; tap it for the night clock. Tap the
  calendar for the month (and your events of the day you tap, when Google
  Calendar is connected). Turn them off in **Settings → Display → Start
  page**.
- The servers' meters moved to the **Servers** page (see below). The start
  page shows a short **Servers** summary instead: one line per server
  (online or offline, CPU, memory, fullest disk), containers and failed
  services. Tap a server to open it, or the card to open the Servers page
  with the meters.
- **"All clear"** no longer takes a card: the status line already says so.
  The card appears when something needs attention.
- The quick actions (wake, terminal, files, containers, discover) are one
  row that scrolls sideways; "Refresh all" is the button at the top.

### The meters on the Servers page

- **Servers** now opens with the meters: the totals of all servers (CPU,
  memory and disk LEDs, network, containers, services), then a card per
  server with its meters and graph, and its menu (connect, wake, terminal,
  files, edit, ...).
- The compact list is one tap away (the list button at the top).

### Scene times: run a scene at a time, or at sunrise / sunset

- Each scene has **When it runs**: add a time, or **sunrise** / **sunset**
  (with up to 2 hours before or after), on every day, weekdays, weekends or
  the days you pick.
- At that time HomeOps **reminds you** with a Run button (as Good morning
  and Good night do), or, if you turn on **Run it by itself**, runs the
  scene and shows what it did, with Undo. A scene that asks first (Good
  night, Away) always asks. HomeOps must be open on one of your devices for
  a scene to run by itself.
- Sunrise and sunset come from your main weather place, so they move with
  the seasons.
- Scene times are synced and also appear in **Messages → Rules**. The old
  "Good morning" (07:30) and "Good night" (22:30) messages are scene times
  of those scenes, so you can now change them in the scene too.
- The message rules themselves stay as they were; the scene times are the
  simple way for scenes.

### APK name with the version

- The Android file is now `HomeOps-Android-1.4.0.apk`, like the Windows
  files.

### iPhone, GitHub and the website

- The code is on GitHub (public, as you asked):
  https://github.com/Rocklerx/HomeOps. Every change to the app makes GitHub
  build the iPhone app on a Mac, for free.
- **iPhone:** `HomeOps-iOS-1.4.0-unsigned.ipa`. Install it with Sideloadly
  and your free Apple ID (steps in `INSTALL.md` and on the website). On
  iPhone, reminders show inside the app (they do not ring), and Google Drive
  sync is not in this build.
- **Website:** https://rocklerx.github.io/HomeOps/ (features, downloads,
  install steps for Windows, Android and iPhone, privacy).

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
| `HomeOps-Windows-1.4.0-Setup.exe` | Windows 10 (1809) / 11, x64. Per-user installer, no administrator rights needed |
| `HomeOps-Windows-1.4.0-portable.zip` | Windows 10 / 11, x64. Unzip and run `HomeOps.exe` |
| `HomeOps-Android-1.4.0.apk` | Android 7.0 and newer phones and tablets (ARM: arm64-v8a, armeabi-v7a) |
| `HomeOps-iOS-1.4.0-unsigned.ipa` | iPhone, iOS 15 or newer. Unsigned: sign and install it with your own Apple ID (Sideloadly) |
| `SETUP_1.3.md` | One-time setup: Google Calendar/Tasks, Home Assistant, Smart Life, Echo, Apple TV, backups |
| `CONNECT_HOME_DEVICES.md` | Click-by-click guide for the smart home |
| `homeassistant-docker-compose.yml` | Home Assistant for C1 (used in `SETUP_1.3.md`) |

All of them are also on https://github.com/Rocklerx/HomeOps/releases.
Checksums are in `SHA256SUMS.txt`, installation steps in `INSTALL.md`.

## Testing

Tested on 30 November 2026 on the development PC. Details in
`docs/TESTING.md` of the project.

- **Automated tests:** 316 tests, 311 passed, 0 failed, 5 skipped. The five
  skipped ones are glass pixel tests that need the Impeller renderer; run
  with `--enable-impeller` all five passed, including three new ones for
  the tab bar: behind a label the page is blurred, between the tabs and
  outside the bar it stays sharp, and the darkening is about 10 %. The tests
  include 44 against a local Ubuntu 24.04 test server, and new tests for
  the Apple TV power button (against a stand-in Home Assistant: confirmed
  only by the reported state, the remote command as a second try, an honest
  "did not report"), the bulb's whites, colours and your own colours, scene
  times at sunset, and the new start page and Servers page. After the last
  small fixes the unit and widget tests ran again: all passed.
- **Android 11 emulator** (it draws with OpenGL ES, like the phone on which
  you saw the glass fault in 1.3.0): the start page shows the clock, the
  calendar and the servers summary, and no Summary or "All clear" card;
  "Meters" opens the Servers page with the meters, the list button
  switches to the list; the bulb sheet shows the whites, the colours and
  My colours, Purple was confirmed by the bulb, and a colour made with the
  picker was saved; the scene editor's "When it runs" saved a time; the
  1.3 checks ran again (Home Assistant stand-in, switching with
  confirmation, Apple TV apps, scenes with Undo, messages, backups, the
  glass measurement, settings tabs, sliding along the tab bar). No HomeOps
  crash.
- **Windows:** built and packaged. It was **not started on this PC**: your
  own HomeOps is installed and open here, and a test copy would use your
  data and connect to your servers. The installer test was skipped for the
  same reason. The Windows code is covered by the automated tests.
- **APK:** signed with the HomeOps key (scheme v2, verified), versionCode
  8, ARM only (no x86_64 code).
- **iPhone:** built by GitHub Actions on a Mac (Xcode 26.6, Flutter 3.50.1);
  the IPA's SHA-256 was checked against the one computed on the Mac. **Not
  tested on an iPhone** (none available here).
- **Not tested:** a real phone, tablet or iPhone; Android 9 (the Fire HD 10
  Plus); your servers, Home Assistant, devices and Google.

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
- iPhone: the IPA is unsigned. With a free Apple ID it must be signed again
  every 7 days (Sideloadly), and installing needs a PC or Mac with iTunes
  and iCloud. On iPhone, reminders do not ring (they show in the app), there
  is no background check, no Google Drive sync in the GitHub build, and no
  mDNS discovery (add servers by address or through Tailscale). It has been
  built, but not tested on an iPhone.
- Scenes that "run by itself" at their time run only on a device where
  HomeOps is open at that moment (within 10 minutes of the time); otherwise
  the reminder with its Run button waits in Messages. Sunrise / sunset
  times need a weather place.
- Phone notifications: Android may deliver a planned reminder a few minutes
  late in deep sleep (HomeOps does not ask for the "exact alarm"
  permission). MIUI and OnePlus stop background work unless HomeOps is
  allowed (see `INSTALL.md`). Windows shows messages only inside HomeOps.
- Server-offline and backup messages come from the device that has HomeOps
  open; the closed phone checks only the weather and Calendar/Tasks.
- Home Assistant: the Alexa Devices integration uses Amazon's non-public
  interface (Amazon can change it); since Home Assistant 2026.11 Echos can
  look unavailable for a moment every few minutes (Amazon's rate limit).
  Apple TV on/off works when Home Assistant has paired it for power control
  (the Companion pairing during setup); an Apple TV that does not report its
  power state shows as "not confirmed", never as off. HomeMate devices must
  be moved to Smart Life to be read.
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

`HomeOps-Android-1.4.0.apk` is signed (APK Signature Scheme v2) with:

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
