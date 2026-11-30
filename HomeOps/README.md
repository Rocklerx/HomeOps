# HomeOps

HomeOps manages Linux homelab servers from Windows, Android and iOS. It talks
to each server directly over SSH and SFTP, on the LAN or through Tailscale.
There is no HomeOps server, no agent, no Docker container and no database on
your servers. Everything HomeOps knows is stored on the device you use, and
each device works on its own; if you want, your devices share their data
through your own Google Drive, end-to-end encrypted with your passphrase.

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
| Terminal | Real interactive shells (PTY) with tabs, resize, copy and paste, full screen, colours and full-screen programs. |
| Files | SFTP browser with upload and download of large files (streamed, cancellable, size-checked), folder download as .tar.gz, create, rename, copy, move, delete, permissions, search, a text editor with atomic saves and conflict detection, and warnings for system paths. Videos and music play in VLC (or another player) straight from the server. |
| Wake-on-LAN | Wake a switched-off server from the app; servers in the same house relay the wake-up packet for each other over SSH, so it also works from outside. |
| Web apps | Containers with a web interface (Jellyfin, Seerr, the *arr apps, Homepage, ...) open in the device's browser with one tap; the start page lists them. |
| Look | Near-black "neon" style with glowing LED meters and oscilloscope graphs (wide metric font on the metric panels only); Liquid Glass tab bar and sidebar; SF Pro on Apple devices, Inter (a free SF-style font) on Windows and Android; colour modes including an all-red night mode. |
| Start page | Today (with a small clock and calendar), the medicine log, what needs attention, a short servers summary that opens the Servers page with all the meters, quick actions (wake, terminal, files), your web apps, recent activity. |
| Sync | Optional Google Drive sync of servers, passwords, SSH keys, host keys, web addresses, the medicine log and the 1.3 settings (places, rules, messages, devices, scenes), encrypted on the device (Argon2id + XSalsa20-Poly1305); Google only stores ciphertext in a hidden app folder. |
| Messages (1.3) | A personal companion: scheduled and contextual messages (medicines, breaks, tasks, calendar events, rain, servers offline, backups, drives), Done / Snooze / Skip, important reminders that stay, quiet hours, history; notifications on the phone. |
| Weather (1.3) | Now, the next 2 hours in 15-minute steps, 24 hours, 7 days and rain alerts for your own places, from Open-Meteo. |
| Home (1.3) | Sockets, bulb, Echo and Apple TV through your own Home Assistant: real states only (a switch shows success only after the device confirmed it), groups, scenes with Undo, essential devices, a night clock. Since 1.4: Apple TV on/off, whites, colours and your own colours for bulbs, scene times (a time or sunrise / sunset; remind or run by itself). |
| Backups (1.3) | Read-only checks of the backup services, timers and status files you pick: OK, running, failed, overdue. |
| Calendar (1.3) | Google Calendar and Tasks, read only, for the Today card and reminders. |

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
test/           unit, widget and integration tests (test/integration needs the lab)
testlab/        scripts that build the disposable WSL test server
installer/      Windows installer script (Inno Setup)
scripts/        build and packaging scripts
tool/           icon generator, SFTP benchmark, Windows toolchain helper
```
