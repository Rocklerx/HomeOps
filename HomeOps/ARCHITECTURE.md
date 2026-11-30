# HomeOps architecture

HomeOps is a single Flutter app (Dart 3.14, Flutter 3.50) for Windows, Android
and iOS. Every device runs the whole application: it connects to the servers
itself and keeps its own data. Nothing has to be installed on the servers;
they only need an SSH server.

```
 HomeOps device (Windows / Android / iOS)                     Linux server
 ┌───────────────────────────────────────────────┐            ┌──────────────────┐
 │ UI (screens, widgets, Riverpod providers)      │            │ sshd             │
 │ Services: monitor, docker, systemd, sftp,      │  one SSH   │  ├ sh  (scripts) │
 │           transfers, terminals, discovery      │ connection │  ├ sftp-server   │
 │ ConnectionManager ── ServerConnection ─────────┼───────────▶│  ├ docker CLI    │
 │ SQLite (servers, history, cache, activity)     │ per server │  ├ systemctl     │
 │ OS secure storage (passwords, private keys)    │            │  └ PTY shells    │
 └───────────────────────────────────────────────┘            └──────────────────┘
```

## Layers

| Layer | Folder | Responsibility |
|---|---|---|
| Core | `lib/core` | Formatting, input validation, POSIX shell quoting, secret redaction, in-app log |
| Models | `lib/models` | Immutable data classes (server, host key, metrics, containers, units, files, activity) |
| Data | `lib/data` | SQLite schema and repositories, secure storage wrapper, settings |
| SSH | `lib/ssh` | Connection lifecycle, host key verification, error classification |
| Services | `lib/services` | Features built on SSH: monitoring, Docker, systemd, SFTP, transfers, terminals, discovery, alerts |
| UI | `lib/ui` | Navigation shell, screens, widgets, theme |
| State | `lib/state` | Riverpod providers that expose services and database changes to the UI |

`AppServices` (`lib/services/app_services.dart`) is the composition root. It
opens the database, creates the repositories and services, and is handed to
the UI through `servicesProvider`. Tests use `AppServices.forTesting()` with an
in-memory database and an in-memory secret store.

## Storage

**SQLite** (`sqlite3` package, `homeops.db` in the app's private support
folder) holds non-secret data: servers and their addresses, SSH key metadata
(type, fingerprint, public key), approved host keys, metric history,
last-known snapshots (metrics, hardware facts, containers, services), the
Docker/systemd inventory with first-seen and removed dates, discovered hosts,
the activity log and settings. A unit test checks that no credential column
exists and that no private key text reaches the database.

**Secure storage** (`flutter_secure_storage`) holds SSH passwords, sudo
passwords, private keys, key passphrases and Tailscale API credentials:
DPAPI-encrypted on Windows, Android Keystore on Android, Keychain on iOS.

The on-device activity log and the in-app debug log pass all messages through
`Redactor`, which masks registered secrets, PEM blocks, bearer tokens and
`password=` style assignments.

## Connections

`ConnectionManager` owns one `ServerConnection` per server. A connection is
opened lazily, the first time a feature needs it, and then shared: monitoring
commands, SFTP, Docker and systemd commands, log streams and terminal shells
are separate SSH channels on the same TCP connection. This avoids repeated
handshakes and keeps the load on the server small.

- **Addresses.** A server has a primary address, an optional Tailscale name
  and alternate addresses. They are tried in order, starting with the last one
  that worked. Identity is tied to the approved host key, not to an IP
  address, so a changed LAN IP is handled without re-approval.
- **Host keys.** dartssh2 reports the server key during the handshake.
  `HostKeyVerifier` accepts it only if it equals the approved key. An unknown
  key aborts the attempt; for user-initiated connections the UI shows the
  fingerprint (with the `ssh-keygen -lf` command to compare it on the server)
  and reconnects after approval. Background connections never show dialogs;
  they add the prompt to a banner instead. A different key than the approved
  one is blocked and logged as a security event; replacing it requires typing
  the server name.
- **Failures** are classified (`ssh_errors.dart`) into offline, timeout,
  authentication, host key, protocol and so on. Network failures are retried
  in the background with exponential backoff (5 s doubling to 5 minutes).
  Authentication and host key problems are not retried until the user acts.
- **Ciphers.** dartssh2 implements encryption in Dart. Measured in an AOT build
  (`tool/sftp_bench.dart`, OpenSSH 9.6 on loopback) SFTP reached about
  14-18 MB/s with chacha20-poly1305, 6 MB/s with aes128-ctr and under 1 MB/s
  with AES-GCM, so HomeOps prefers chacha20-poly1305, then AES-CTR, and uses
  GCM only if nothing else is offered.
- **sudo.** Privileged commands are wrapped as
  `sudo -k -S -p "" -- sh -c '<command>'` and the password is written to
  sudo's stdin. It never appears in a command line or log. Passwordless sudo
  uses `sudo -n`.

## Command safety

Remote commands are fixed templates. Values that come from the UI or from the
server are validated (`Validators`) and quoted with `shQuote` before they are
inserted. Docker actions accept only 12-64 character hex container ids that
appear in the server's own listing; systemd actions accept only unit names
from the server's own listing; verbs come from enums (`ContainerAction`,
`ServiceAction`). There is no free-form "run command" feature outside the
interactive terminal.

## Monitoring

`MonitorService` ticks once a second and polls each monitored server when its
interval is due: every 15 s by default and every 3 s while that server's
detail view is open. A poll is one `sh` process that prints `/proc/stat`,
`/proc/meminfo`, `/proc/net/dev`, `/proc/diskstats`, `/proc/loadavg`, `df`,
thermal and hwmon sensors, removable/USB flags, IP addresses and the process
count between markers (`Collector.metricsScript`). Rates (CPU %, network and
disk throughput) are computed on the device from two consecutive samples,
using `/proc/uptime` as the clock so that reboots and counter resets are
detected. Hardware and OS facts are collected once per connection. Nothing is
estimated: a value the server does not expose is shown as unknown.

History samples are written every 60 s (configurable) and kept for 7 days
(configurable, up to 90). The last snapshot of each server is cached so that
an offline server still shows its last known state, labelled with its age.

## Docker and systemd

Docker is used through the `docker` CLI over SSH (`docker ps`, `inspect`,
`stats`, `logs`, `start`, `stop`, `restart`). The Docker socket is never
forwarded or exposed. If the user is not in the `docker` group and sudo is
configured, HomeOps retries with sudo and keeps using it for that server while
the app runs. After
every action the container is inspected again and the result reports the real
state.

systemd units are listed with `systemctl list-units` and
`list-unit-files`. Actions run through sudo when configured and are verified
with `systemctl show`. Logs come from `journalctl -u`.

Both inventories are reconciled with the database, so new and removed
containers or services are recorded in the activity log and removed ones stay
visible as history.

## Files

`SftpService` wraps the SFTP subsystem (one shared channel per connection).
Saves in the text editor write a hidden temporary file next to the original,
check its size, copy the permissions and rename it over the original; if the
file changed on the server since it was opened (size or modification time),
the save is refused unless the user overrides. Server-side copy uses `cp -a`;
moves use SFTP rename and fall back to `mv -n` across filesystems; search uses
`find`.

`TransferManager` runs at most two transfers at a time. Uploads stream into a
hidden `.homeops-part` file that is renamed into place after its size was
verified. Downloads stream into a local `.part` file. Cancelled or failed
transfers remove their partial files. Folders are downloaded as a `.tar.gz`
produced by `tar` on the server and streamed, so no temporary archive is
created there.

## Terminal

Each terminal tab is an SSH shell channel with a pseudo terminal
(`xterm-256color`), rendered by `xterm.dart`. Output is decoded as streaming
UTF-8; window size changes are sent to the server; Ctrl+C and other control
keys are passed through.

## Discovery

Discovery is read-only and never adds or trusts anything by itself.

- Tailscale: on Windows the local `tailscale status --json` (no credentials
  needed). On mobile, other apps cannot query the Tailscale client, so the
  Tailscale API is used with a read-only token or an OAuth client
  (`devices:core:read`) that the user provides.
- mDNS for `_ssh._tcp` and `_sftp-ssh._tcp` (not on iOS, which requires a
  multicast entitlement from Apple).
- An opt-in TCP scan of the local subnet on the configured SSH ports.

For each candidate HomeOps reads the SSH host key without logging in and
matches it against approved keys and Tailscale node ids, which identifies
known servers even when their address changed.

## UI

`AppShell` shows a sidebar on wide windows (at least 700 logical pixels) and a
bottom bar with Overview, Servers, Services and More on narrow screens (both
Liquid Glass since 1.2.1, see below). Each section has its own navigator, so
switching sections keeps your place. Status
is always shown as text plus an icon, never by colour alone. Riverpod
providers re-read database tables when they change and throttle live updates
to one rebuild per 400 ms.

## Added in 1.2.0

### Play in VLC (`lib/services/media`)

`MediaStreamServer` is a small HTTP server inside the app that a player on
the same device reads from. It binds `127.0.0.1` with a port chosen by the
system (never a network interface), serves one remote file per session at
`http://127.0.0.1:<port>/<128-bit random id>/<file name>`, answers only GET
and HEAD with single byte ranges (players seek with ranges), sends nothing
else (no listing, read-only) and closes when the last session ends (Stop,
or 2 hours without a request). `SftpMediaSource` reads each requested range
over the server's existing SSH connection with its own SFTP file handle
(64 KB pipelined reads), so several player connections work at once and a
player that disconnects cancels its read. `MediaPlayerLauncher` hands the
link to VLC (Android intent with the MIME type, `org.videolan.vlc` first,
else the system chooser; Windows `vlc.exe` from Program Files or the
registry, else a temporary `.m3u8` opened with the default app). On
Android `StreamService` (foreground service, type `mediaPlayback`) keeps the
app from being frozen in the background while the player runs; its
notification has a Stop button.

### Google Drive sync (`lib/services/sync`)

- `GoogleAuth`: OAuth 2.0 for installed apps (RFC 8252) in the device's
  browser: authorization code + PKCE (S256), one-time redirect to
  `http://127.0.0.1:<port>` (loopback only, random `state`, closes after one
  answer or 5 minutes). Scopes `drive.appdata` (HomeOps' hidden app folder
  only) plus `openid email`. The refresh token is kept in secure storage. The
  Desktop OAuth client is used on every platform, so no Google Play Services
  are needed. Its id and secret come from the build
  (`--dart-define-from-file`, made by `scripts/google_defines.ps1` from the
  file in the signing folder); Google treats installed-app secrets as public.
- `SyncCrypto` / `SyncMeta`: a random 32-byte data key encrypts every file
  (NaCl secretbox, XSalsa20-Poly1305, random nonce). The data key is stored on
  Drive only wrapped with a key derived from the sync passphrase (Argon2id,
  19 MiB, 2 passes; RFC 9106 test vector in the tests). Each device keeps
  the data key in secure storage after the passphrase was entered once.
- `SyncEngine`: every device writes only its own file
  (`homeops-dev-<device id>.bin`) with the full state it knows; it reads the
  others' files and, per record, keeps the newest change (deletions are
  tombstones kept 180 days). The `sync_records` table remembers what was last
  synced (hash and time per record), which is how edits and deletions made
  anywhere in the app are noticed without hooks in every screen. Records:
  servers (without device-local columns such as the last working address),
  the allowed secret names only (server and sudo passwords, SSH private keys
  and passphrases; never the sync key or sign-in tokens), SSH key metadata,
  approved host keys, web addresses, medicines and the medicine log. On a
  device's first sync, a server that matches one already in the sync (same
  user and same name or address) takes over the other device's id, history
  included.
- `SyncService`: the states shown in Settings (not configured, signed out,
  choose / enter passphrase, ready), and when to sync: at start, on resume,
  6 s after a change to a synced table, every 10 minutes.

### Neon look (`lib/ui/neon`)

`LedMeter`/`LedColumn` (segment meters with glow), `ScopeGraph` (grid, glow,
fill, right-edge markers, gaps, heat-coloured lines), `NeonCard` and friends.
`TimeSeriesChart`, `UsageBar`, `Sparkline` and `StatTile` are built on them,
so fl_chart is no longer used. The colour modes (`Phosphor`) recolour the
whole rendered app with one `ColorFilter` at the root; red is the night mode.
`ServerDashboard` is the server's Overview tab; the start page is
`overview_screen.dart`.

### Medicine log (`lib/data/medication_repository.dart`)

Schema v3 adds `medications` and `medication_log` (one row per logged dose,
id `<medicine>:<day>:<slot>` so the same dose logged on two devices is one
record when syncing) and `sync_records`.

## Added in 1.2.1

### Fonts (`lib/ui/theme.dart`)

`uiFontFamily` is the interface font: `null` on iOS and macOS, so Flutter
uses the system font (SF Pro), and the bundled Inter 4.1 (SIL OFL) on
Windows, Android and Linux. Apple's SF licence allows the font only on Apple
platforms and forbids embedding it, so it is not bundled. `uiTracking(size)`
gives every text style Apple-like tight letter spacing (Inter's dynamic
metrics formula). Michroma, the wide face of the neon look, is only used
through `Neon.title`, i.e. by `NeonCard(metric: true)` (Summary, the server
dashboard's metric panels, `ChartCard`) and `StatTile`; other cards use
`Neon.heading` (interface font). `ScopeGraph` passes the interface font to
its painter, which does not inherit text styles.

### Liquid Glass (`lib/ui/neon/glass.dart`)

Drawn by the app, no package. `GlassSurface`: `BackdropFilter` (blur 18
composed with a saturation boost of 1.8) under a translucent tint, a sheen
on the upper half, a rim that is bright at the top, and a shadow drawn only
outside the shape (`BlurStyle.outer`) so the glass stays clear; `blur: 0`
skips the backdrop filter where only a still background is behind it.
`GlassBubble` marks the selected item, `GlassTile` is a tile for an already
blurred surface, `GlassBackdrop` is faint coloured light behind the desktop
sidebar.

- Phones: the shell's `Scaffold` uses `extendBody` with `GlassTabBar` (a
  floating capsule, at most 460 px wide, with a sliding glass drop; each item
  is one semantics button with its selected state). The body's
  `MediaQuery.padding.bottom` is then the bar's height. Pages built with
  `PageScaffold(scrollUnderBar: true)` drop their bottom safe area and
  `pagePadding()` adds that height, so lists run on under the glass and
  their last item still scrolls clear. Pages with controls at the bottom
  (terminal, log viewer, text editor; the server's Terminal tab) keep the
  safe area. `GlassBarScope` tells a page that the bar is there: the start
  page then floats its status line in glass above the bar. The More page
  is a blurred glass sheet.
- Wide windows: the sidebar is a floating glass panel (tint only, over
  `GlassBackdrop`) with the selected section in a `GlassBubble`.

## Added in 1.3.0

Database schema v4 adds `weather_places`, `reminder_rules`, `messages`,
`backup_jobs`, `home_devices`, `home_groups`, `scenes` and `shared_settings`
(all synced through a generic column-checked sync kind) and the device-only
caches `weather_cache`, `google_cache` and `backup_state`.

### Liquid Glass v2 (`shaders/liquid_glass.frag`, `lib/ui/neon/glass.dart`)

A fragment shader used as a backdrop filter (`ImageFilter.shader`, Impeller
only): the centre stays clear, a band at the rim bends the backdrop like a
lens with a little colour split. `GlassStyle` carries the transparency
slider (`glassTint`) and "Reduce transparency". Without Impeller (Android 9)
the glass falls back to a blur.

### Companion (`lib/services/companion`)

`CompanionEngine` holds the rules as pure functions of a `CompanionContext`
(time, quiet hours, medicines and doses, forecast, calendar events, tasks,
server health, backup states, drives). `decide()` returns the messages to
create, the ones whose reason is gone and snoozes that ended; `plan()` lists
the time-based ones of the next 36 hours, which `CompanionService` hands to
the system as scheduled notifications (`LocalMessageNotifier`, Android) so
they ring with HomeOps closed. A message's id is its key (rule, subject,
day, time), so it exists once, also across synced devices. Notification
buttons work in a background isolate (`companionNotificationBackground`).
`background.dart` registers a workmanager task (every 30 minutes, network
required, phones only) that refreshes the weather and Calendar/Tasks and
runs the rules; it skips itself while the app ran the rules in the last
5 minutes.

### Weather (`lib/services/weather`)

Open-Meteo forecast and geocoding client, per-place cache, refresh when older
than 30 minutes; `rainOutlook()` finds the next wet 15-minute or hourly step.

### Google Calendar and Tasks (`lib/services/google/google_data.dart`)

The same `GoogleAuth` as sync, with the read-only scopes added only on
"Connect" (incremental authorisation, same account enforced). GET requests
only; answers cached in `google_cache` on the device.

### Backups (`lib/services/backup`)

`BackupScripts` are fixed read-only shell scripts (systemctl list/show,
find + stat + head of files named `backup-status.txt`), unit names and paths
validated and shell-quoted. `BackupJudge` decides OK / Running / Failed /
Overdue / Unknown from the unit result, the timer schedule and the status
file. Results go to `backup_state` and from there into the companion.

### Home Assistant (`lib/services/home`)

`HaConnection` is one WebSocket connection (auth with the long-lived token,
`get_states`, `subscribe_events state_changed`, `call_service`).
`HomeService` connects to the home Wi-Fi and Tailscale addresses at once
(Tailscale preferred), keeps every entity's state from the pushed events and
reconnects with back-off. Every action waits for the device's reported state
(10 s, 15 s for the Apple TV app) before it reports success; otherwise "not
confirmed". `SceneRunner` plans a scene (essential devices skipped,
ask-before-off devices make it ask, missing devices reported), runs device
steps in parallel and HomeOps steps (colour mode, pages, waits) in order,
and can undo the confirmed changes for 30 seconds. Tests use a stand-in Home
Assistant (`test/support/fake_ha.dart`, also `tool/fake_ha_server.dart` for
the emulator).
