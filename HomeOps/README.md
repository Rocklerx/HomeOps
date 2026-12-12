# HomeOps

HomeOps manages Linux homelab servers from Windows, Android, iOS and, since
1.7, any browser. The apps talk to each server directly over SSH and SFTP, on
the LAN or through Tailscale. Nothing is installed on your servers; only the
optional website (HomeOps Web) runs one small program, its core, on a server
you pick. Everything HomeOps knows is stored on the device you use, and each
device works on its own; if you want, your devices share their data through
your own Google Drive, end-to-end encrypted with your passphrase.

![HomeOps on Windows, first start](docs/screenshots/windows-overview.png)

## Features

| Area | What you get |
|---|---|
| Servers | Any number of servers, each with several addresses (LAN IP, Tailscale IP or MagicDNS name). The last working address is tried first. Offline servers keep their last known data, marked with its age. |
| Discovery | Read-only discovery from the local Tailscale client (desktop), the Tailscale API with a read-only token or OAuth client (mobile), mDNS and an opt-in LAN port scan. Nothing found is trusted or added automatically. |
| Security | Host key approval on first use, changed keys blocked and logged, passwords and private keys in OS secure storage (Windows DPAPI, Android Keystore, iOS Keychain), sudo passwords sent on stdin only, a local activity log. |
| Monitoring | CPU (total and per thread), load, memory and swap, filesystems (including USB and network mounts), disk I/O, network throughput, temperatures where sensors exist, uptime. History charts are stored on the device. Values that cannot be read are shown as unknown, never invented. |
| Docker | Container list with state, health, ports, compose project and live CPU/memory; start, stop and restart with the real state checked afterwards; logs (tail and live follow); inspect with environment values masked. Uses the docker CLI over SSH; the Docker socket is never exposed or forwarded. |
| systemd | Service list with active and enabled state; start, stop, restart, enable and disable with the result checked; status and journal logs. Only unit names reported by the server can be acted on. |
| Terminal | Real interactive shells (PTY) with tabs, resize, copy and paste, full screen, colours and full-screen programs. Since 1.8: a visible cursor, Select all / Copy / Paste on the toolbar and in the menu after touch and hold or a double tap, a tap on the command line moves the cursor there, Ctrl+C copies when text is selected (otherwise it stops the program), pasted lines end the way Enter does. |
| Files | SFTP browser with upload and download of large files (streamed, cancellable, size-checked), folder download as .tar.gz, create, rename, copy, move, delete, permissions, search, a text editor with atomic saves and conflict detection, and warnings for system paths. Videos and music play in VLC (or another player) straight from the server. |
| Wake-on-LAN | Wake a switched-off server from the app; servers in the same house relay the wake-up packet for each other over SSH, so it also works from outside. |
| Web apps | Containers with a web interface (Jellyfin, Seerr, the *arr apps, Homepage, ...) open in the device's browser with one tap; the start page lists them. |
| Look | Near-black "neon" style with glowing LED meters and oscilloscope graphs (wide metric font on the metric panels only); Liquid Glass tab bar and sidebar; SF Pro on Apple devices, Inter (a free SF-style font) on Windows and Android; colour modes including an all-red night mode. |
| Start page | Today (with a small clock with a smoothly sweeping second hand, the calendar, the medicine log as one row of chips and, on the iPhone, last night's sleep), what needs attention, a short servers summary with small LED meters for CPU, RAM, disk and temperature that opens the Servers page with all the meters, quick actions (wake, terminal, files), your web apps. |
| Drives (1.5) | A **Mount** button for a drive that is in the server's own `/etc/fstab` but not mounted: checks the drive is plugged in, mounts it with your sudo, checks that the drive from fstab is what got mounted, offers to restart the containers that ran without it; **Why?** shows the system's own messages about the drive; **Safely unmount** only when nothing uses it. Never repairs, formats or forces anything. |
| Sync | Optional Google Drive sync of servers, passwords, SSH keys, host keys, web addresses, the medicine log and the 1.3 settings (places, rules, messages, devices, scenes), encrypted on the device (Argon2id + XSalsa20-Poly1305); Google only stores ciphertext in a hidden app folder. Since 1.5 the iPhone app syncs too. |
| Messages (1.3) | A personal companion: scheduled and contextual messages (medicines, tasks, calendar events, rain, servers offline, backups, drives), Done / Snooze / Skip, important reminders that stay, quiet hours, history; notifications on the phone. Since 1.5: opened from the bell, swipe a message away (with Undo), upcoming and history folded, history by kind and period. Since 1.5.1 the friendly ones (Good morning, Have a nice day, Remember to eat dinner, Good night) are the greeting of "Today" instead of notifications. Since 1.8: notifications ring on Android (with a test button and a link to the phone's own settings for HomeOps), the iPhone shows them too (looked for whenever iOS lets HomeOps run in the background, at most every 20 minutes; not instant), and a Home Assistant device that stays offline for 5 minutes gets a message. |
| Weather (1.3) | Now, the next 2 hours in 15-minute steps, 24 hours, 7 days and rain alerts for your own places, from Open-Meteo. Opens from the weather line in "Today". |
| Home (1.3) | Sockets, bulb, Echo and Apple TV through your own Home Assistant: real states only (a switch shows success only after the device confirmed it), groups, scenes with Undo, essential devices, a night clock. Since 1.4: Apple TV on/off, whites, colours and your own colours for bulbs, scene times (a time or sunrise / sunset; remind or run by itself). Since 1.5: the Apple TV's now playing, volume, a full remote and a one-tap shortcut to its Bluetooth settings (the way is recorded once). Since 1.7 the way keeps Home, has a Reset, and its playback waits 1 s after OK, Home and Back. |
| Backups (1.3) | Read-only checks of the backup services, timers and status files you pick: OK, running, failed, overdue. |
| Calendar (1.3) | Google Calendar and Tasks for the Today card and reminders. Since 1.5: a Calendar page with a dot on every day that has events, the day's events with their details, and adding, changing and deleting events in your Google Calendar. |
| Apple Health (1.5, experimental) | On the iPhone, HomeOps can read your sleep and the medication doses you log in the Health app (read only) and share them with your other devices through the sync. Since 1.6 it reads the installed copy's own code signature and says whether the Apple Health permission is really in it. Apple gives that permission only to apps signed with a paid developer account; a copy signed with a free Apple ID cannot have it. |
| Users (1.6) | An admin who signs in with a user name and password (only a salted PBKDF2 hash is kept) and users who see only what the admin ticks; a guest preset. Pages a user may not open are not built; Google data, medicines and messages stay the admin's. The round picture on the start page opens the menu. Since 1.8: "Forgot password?" sets a new admin password after the sync passphrase is entered (a device without the sync explains what to do). |
| Layout (1.6) | Your own order of the tab bar, More and the sidebar (2 to 5 tabs on a phone) and of the parts of the start page and the Home page; parts can be hidden. Synced. |
| Music (1.6) | Your own Navidrome (or another Subsonic server): Listen Now, albums, artists, playlists, favourites, search; an Apple Music style player with Up Next, shuffle, repeat and volume; played songs are reported to the server. Token sign-in: the password is never sent. Since 1.7 the phone's own player holds the whole queue (the next song starts by itself, also with the screen locked), with the lock screen, notification, Control Center and headset controls; the speaker button opens the system's own picker (AirPlay and Bluetooth on the iPhone, the output switcher on Android). Since 1.8: a sleep timer (15, 30 or 45 minutes, 1 hour, 1 hour 30 minutes, or the end of this song) that lets the playing song finish; songs, albums and playlists can be downloaded to the device (original or smaller files) and play without the server; they count as the app's data, not its size, are left out of backups and are listed on the Downloaded page. |
| Looks and icons (1.7) | Nine looks (Neon, the original, plus Midnight, Graphite, Black for OLED, Ocean, Sunset, Forest, Lavender, Rose), each dark and light, with an optional soft light behind the pages; ten app icons for the home screen on Android and iPhone. |
| HomeOps Web (1.7) | The app itself in any browser, with the phone, tablet or desktop layout by the window size. A small core on one of your servers serves it after a sign-in with the HomeOps admin's user name and password, listens on 127.0.0.1 only and is shared with your own tailnet by Tailscale Serve (HTTPS). The browser keeps no data: it gets everything through the encrypted sync, and the core passes SSH (still encrypted end to end), Home Assistant and Navidrome on only to the addresses the app sent. |
| Updates (1.8) | Settings → About → Check for updates asks GitHub for the newest release (once a day by itself if you allow it). Android downloads it and opens the system installer, Windows runs the new Setup and opens HomeOps again, the iPhone opens the release page (install with Sideloadly), and the app updates HomeOps Web on your server. A file is installed only when its checksum is in the release's list signed with the HomeOps release key. |
| Settings search (1.8) | A search box at the top of Settings: a word such as timeout, icon, password or sync lists the matching settings, and a result opens its tab and shows the setting. |

## Downloads

Windows installer and portable zip, Android APK and the unsigned iPhone IPA:
[GitHub releases](https://github.com/Rocklerx/HomeOps/releases).
[`releases/INSTALL.md`](releases/INSTALL.md) explains how to install them
(the iPhone app is signed with your own free Apple ID, using Sideloadly).
The website: https://rocklerx.github.io/HomeOps/ (source in
[`website/`](website/)).

The iPhone app is built by GitHub Actions on a Mac
([`.github/workflows/ios.yml`](../.github/workflows/ios.yml)); the website
is published by [`.github/workflows/pages.yml`](../.github/workflows/pages.yml).

## Documentation

- [ARCHITECTURE.md](ARCHITECTURE.md): how the app is put together and why
- [docs/BUILDING.md](docs/BUILDING.md): build HomeOps for Windows, Android and iOS
- [docs/TESTING.md](docs/TESTING.md): automated tests and the local test lab, with the latest results
- [docs/SERVER_SETUP.md](docs/SERVER_SETUP.md): prepare a server (SSH key, sudo, Docker group)
- [docs/SETUP_1.8.md](docs/SETUP_1.8.md): one-time steps for 1.8 (notifications with sound and on the iPhone, music downloads, updates from inside the app, the forgotten admin password)
- [docs/SETUP_1.7.md](docs/SETUP_1.7.md): one-time steps for 1.7 (the Apple TV's Bluetooth way with Reset, music, app icons, looks, HomeOps Web on your server, Apple Health)
- [docs/SETUP_1.6.md](docs/SETUP_1.6.md): one-time steps for 1.6 (the Apple Health check, the Apple TV's Bluetooth way again, medicine times, users, layout, music)
- [docs/SETUP_1.5.md](docs/SETUP_1.5.md): one-time steps for 1.5 (Google Calendar changes, the iPhone, Apple Health, the Apple TV's Bluetooth way, the Mount button)
- [docs/SETUP_1.3.md](docs/SETUP_1.3.md): one-time setup for Google Calendar/Tasks, Home Assistant, Smart Life, Echo, Apple TV and backups
- [docs/CONNECT_HOME_DEVICES.md](docs/CONNECT_HOME_DEVICES.md): click-by-click guide for the smart home
- [CHECKLIST.md](CHECKLIST.md): requirement-by-requirement completion status
- [DEVELOPMENT_LOG.md](DEVELOPMENT_LOG.md): what was done, decided and found during development

## Project layout

```
lib/core        formatting, validation, shell quoting, secret redaction, logging
lib/models      plain data classes
lib/data        SQLite schema and repositories, secure storage, settings
lib/ssh         connections, host key verification, error classification
lib/services    monitoring, Docker, systemd, SFTP and transfers, terminals, discovery
lib/ui          theme, navigation shell, screens and widgets
lib/webapp      HomeOps Web in the browser: the session, the SSH relay socket
lib/web_core    HomeOps Web's core for the server (sign-in, files, relay, proxy)
web/            the browser page, its icons and sqlite3.wasm
test/           unit, widget and integration tests (test/integration needs the lab)
testlab/        scripts that build the disposable WSL test server
installer/      Windows installer script (Inno Setup)
scripts/        build and packaging scripts
tool/           icon generator, SFTP benchmark, Windows toolchain helper
```
