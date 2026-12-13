# Completion checklist

Status per requirement of the HomeOps specification.

- **Done**: implemented and verified by automated tests or by running the build.
- **Done (not auto-tested)**: implemented; checked by reading/using it, but no automated test.
- **Partial**: works with stated limits.
- **Blocked**: needs something that is not available on the development PC.

## Deliverables

| Item | Status | Evidence |
|---|---|---|
| Windows installer | Done | `releases/HomeOps-Windows-1.7.0-Setup.exe` (1.7.0): built and packaged. Not test-installed: since 29 Nov the owner's own HomeOps is installed and in use on the development PC, and the test would replace it and delete its data. 1.3.0's installer was test-installed, started and uninstalled cleanly on 28 Nov |
| Windows executable (portable) | Done | `releases/HomeOps-Windows-1.7.0-portable.zip`; built (with the music plugin and the ten app icon pictures, checked in the zip; the 1.6 HomeOps Web page is gone). Not started on the development PC (it would open the owner's data and contact his servers); covered by the automated tests |
| Android APK | Done | `releases/HomeOps-Android-1.7.0.apk` (1.7.0, ARM only): signed with the release key and verified (versionCode 12, no x86_64 code). An x86_64 build of the same code was tested through the app's screens on the Android 11 emulator (1.0.1 also on Android 9; the Android 9 emulator image no longer boots on this PC). The owner uses earlier versions on his devices |
| iOS IPA | Done (unsigned), since 1.4.0 | Built by GitHub Actions on a Mac (`.github/workflows/ios.yml`): `HomeOps-iOS-1.7.0-unsigned.ipa` (the nine alternate app icons and background audio checked in its Info.plist), and since 1.5.0 `HomeOps-iOS-1.7.0-health-test.ipa` (ad-hoc signature with the HealthKit permission, which a free Apple ID cannot keep; checked in the file), on the GitHub release; signed and installed by the owner with Sideloadly and a free Apple ID. Not tested on an iPhone here; the owner used 1.6.0 on his iPhone from 2 to 5 Dec (his findings are in "Added and fixed in 1.7.0") |
| Release folder with notes, version, SHA-256 checksums, install instructions | Done | `releases/` |
| HomeOps Web (website, 1.7.0) | Done (Tailscale Serve and the owner's data not tried) | `scripts/build_web_core.ps1` builds the app for browsers and the Linux core; on C1 in Docker (`homeops-web`, 127.0.0.1:47900, restarts by itself), closed until the app's Connect; anonymous denial checked on C1 before and after the site was copied |
| Development log and checklist | Done | `DEVELOPMENT_LOG.md`, this file |

## Architecture constraints

| Requirement | Status | Notes |
|---|---|---|
| No HomeOps server, backend, cloud service | Done | The app is self-contained; it only opens SSH connections to your servers (and, if you configure them, the Tailscale API and, since 1.2.0, your own Google Drive for the end-to-end encrypted sync) |
| Nothing installed on servers (no agent, daemon, container, database) | Done | Only standard tools already on the server are used (`sh`, `/proc`, `df`, `docker`, `systemctl`, `journalctl`, `sftp-server`) |
| Direct SSH/SFTP over LAN or Tailscale | Done | Integration tests against OpenSSH 9.6 |
| Local SQLite persistence | Done | Database tests |
| Devices work independently | Done | Each device has its own database and secure storage and works offline; since 1.2.0 an optional end-to-end encrypted Google Drive sync (owner's request) |

## Servers and discovery

| Requirement | Status | Notes |
|---|---|---|
| Not limited to three servers | Done | Any number of servers |
| Never assume servers are online | Done | Integration test stops sshd: offline detected, cached data shown, reconnect works |
| Multiple addresses, last good address first | Done | Integration test (failing primary, working alternate) |
| Identity kept across IP changes (Tailscale identity, host key) | Done | Unit test: same key on a new address is trusted; discovery matches by node id and host key |
| Discovery read-only, nothing trusted automatically | Done | Probe reads the host key without logging in (integration test) |
| No assumption of Tailscale API access | Done | Desktop uses the local client; mobile asks for a read-only token or OAuth client |
| Tailscale and mDNS discovery against real networks | Partial | Parsers tested with captured JSON; no live tailnet or mDNS test |

## Monitoring

| Requirement | Status | Notes |
|---|---|---|
| CPU, memory, storage, network, hardware, uptime | Done | Integration test cross-checks with server tools |
| Temperatures | Partial | Parsed from hwmon/thermal; tested with sample data only (the lab has no sensors) |
| History charts | Done | Stored in SQLite, downsampled (database test); charts in the UI |
| No fabricated values | Done | Missing values shown as unknown; unit tests for missing sensors and missing fields |
| Light load on servers | Done | One shell process per poll, 15 s default interval, shared connection |

## Docker

| Requirement | Status | Notes |
|---|---|---|
| Start, stop, restart, inspect, logs, refresh | Done | Integration tests |
| Verify the real state after every action | Done | `docker inspect` after each action (integration test checks it independently) |
| No unrestricted Docker socket, no public Docker API | Done | docker CLI over SSH only |
| Validated input | Done | Ids must come from the server's listing (integration test) |

## systemd

| Requirement | Status | Notes |
|---|---|---|
| Start, stop, restart, enable, disable, status, logs | Done | Integration tests, each action verified |
| No arbitrary commands from unvalidated input | Done | Unit names only from the server's listing, fixed verbs (integration test) |
| Clear messages without rights / wrong sudo password | Done | Integration tests |
| Narrow sudoers rules (systemctl only) | Not supported | Privileged commands run as `sudo sh -c`, so full sudo is needed (documented) |

## Added in 1.1.0 (owner requests, 27 Nov 2026)

| Requirement | Status | Notes |
|---|---|---|
| Wake-on-LAN, homeserver and homeserver2 waking each other | Done (tested against the lab; not yet on the real servers) | Relay over SSH through a server on the same network (same router), plus a direct packet from the device; details detected automatically |
| Open a container's web page in the device's browser | Done (unit tested; Open button to be tried on the real servers) | Published ports, host networking, shared networks (Gluetun), Homepage/Traefik/Caddy labels, own address |
| Smaller Android APK | Done | ARM only (arm64-v8a + armeabi-v7a), 47.0 MB instead of 71.9 MB; checked that no x86_64 code is inside |
| Open videos in VLC or another player | Done in 1.2.0 | See below |

## Added in 1.2.0 (owner requests, 27-28 Nov 2026)

| Requirement | Status | Notes |
|---|---|---|
| Play videos in VLC / an external player, APK size kept | Done | Stream from the server through a loopback-only link; no player inside the app (APK size unchanged by it). Stream server unit tests, lab test over SFTP, emulator run with VLC for Android |
| Task Manager OG-style metrics "to the glow level" | Done | Neon panels, glowing LED meters, oscilloscope graphs with markers and gaps, per-thread grid; own drawings and a free (OFL) font, no TMOG assets or name in the app |
| Start page ideas b-f (server cards, app launcher, needs attention, quick actions, instant start) | Done | Start page with cached data shown at once |
| All-red night mode | Done | Colour modes incl. red; one colour filter for the whole app |
| Medicine log: morning/night logging widget and history, no alarms | Done | Start-page card, 30-day history, medicines list; the owner's medicines are entered in the app, not in the code |
| Sync all devices with a Google account, passwords and SSH keys included | Done (tested with a fake Google; needs the owner's sign-in on real devices) | Google Drive app folder, end-to-end encrypted with a sync passphrase |
| No money | Done | Google Drive API, Google sign-in in testing mode, VLC and the Michroma font are free |

## Added in 1.2.1 (owner requests, 28 Nov 2026)

| Requirement | Status | Notes |
|---|---|---|
| TMOG font only on the metrics (summary, server metrics, usage graphs) | Done | `NeonCard(metric: true)` for Summary, the dashboard's metric panels and the graph cards; widget test checks the font of a metric and a normal card |
| The rest of the UI in Apple's San Francisco (SF Pro) | Done, with Inter on Windows/Android | SF Pro is used on iOS/macOS (system font). Apple's licence forbids putting SF in Windows or Android apps, so they use Inter (free, OFL), the closest free match, with Apple-like letter spacing. Unit test per platform |
| Liquid Glass bottom bar / sidebar like iOS | Done | Own glass drawing (blur, tint, rim, sliding selection drop); content scrolls under the phone bar; floating glass sidebar; glass More page. Widget tests (buttons, selection, padding under the bar); emulator screenshots |

## Added in 1.3.0 (owner requests, 28 Nov 2026; plan `docs/PLAN_1.3.md`)

| Requirement | Status | Notes |
|---|---|---|
| 1. Meter for the external HDD on homeserver2 | Done | `/mnt/hdd` gets an "External HDD" meter automatically (USB drives once seen), "Not connected" when unplugged; Storage → Meters. Unit tests; not seen on the owner's server yet |
| 2. Liquid Glass like iOS 27 + transparency setting | Done | Own refraction shader (Impeller), Clear…Tinted slider, Reduce transparency, blur fallback (Android 9). Pixel test with Impeller; emulator screenshots on Android 11. The Android 9 emulator image no longer boots on this PC, so the blur fallback was not seen on a device |
| 3. Apps grouped by server | Done | Foldable groups, offline dimmed, Wake up |
| 4. Medicine log without scrolling | Done | Today + medicine first on phones/portrait |
| 5. Companion: messages and reminders, Done/Snooze/Skip, history, important reminders that stay, quiet hours, no repeats | Done | 13 default rules; notifications on the phone; background check every 30 min on Android. Unit tests with a movable clock |
| 6. Weather: now, hourly, rain chance and amount, daily, rain notifications | Done | Open-Meteo (free); tested with recorded answers |
| 7. Echo (online, now playing, controls where supported) and HomeMate sockets/bulb (real state, green/red, unavailable, groups, scenes; success only when confirmed) | Done, needs the owner's Home Assistant | Through Home Assistant (Alexa Devices, Ping, Tuya via Smart Life). Tested against a stand-in Home Assistant; `SETUP_1.3.md` |
| 8. Apple TV: availability, current app, quick launch Neptune / YouTube / Netflix, clear feedback, no false claims | Done, needs the owner's Home Assistant | Buttons only for apps the Apple TV reports; "open" only after it reported the app |
| 9. Scenes Good morning / Movie time / Good night / Away, respecting safety and confirmation settings | Done | Essential and ask-before-off devices, Good night and Away ask first, per-step confirmation, Undo 30 s, night clock, morning view |
| Google Calendar and Tasks (for the companion) | Done, needs the owner's Google Cloud step | Read only (`calendar.events.readonly`, `tasks.readonly`); tested with recorded-style answers |
| Backup checks (for "Your backup failed") | Done | Read-only discovery and checks, OK/Running/Failed/Overdue/Unknown; not run against the owner's backups |
| No money | Done | Home Assistant, Smart Life, Open-Meteo, Google APIs in testing mode are free |

## Added in 1.3.1 (owner's feedback on 1.3.0, 29 Nov 2026)

| Requirement | Status | Notes |
|---|---|---|
| 1. Settings grouped into tabs (less scrolling) | Done | Display · Accounts · Servers · Security · About; all five fit across a phone. Widget test; emulator: tabs 216 px each on a 1080 px screen |
| 2. Slide along the phone tab bar; open the item where the finger is lifted (also after touch and hold) | Done | Glass drop follows the finger, a tick per item, opens on release; tap unchanged. Widget tests; emulator: slide Overview → Servers and hold + slide Overview → Home |
| 3. "Reduce transparency" was still see-through; Clear showed a still reflection instead of what is behind the bar | Fixed | Solid colour when reduced; the shader's OpenGL ES flip (wrong since Flutter 3.47) is only used where still needed; Clear has no blur. Impeller pixel test for a bar at the bottom; emulator (OpenGL ES) measurement: bar changes with the page (8.7 vs 10.7), reduced bar does not (0) |
| 4. Step-by-step procedure to connect the home devices | Done | `CONNECT_HOME_DEVICES.md` (Home Assistant on C1, Smart Life, Echos, Apple TV, checks, fixes); `SETUP_1.3.md` corrected (Tuya user code) |
| 5. Free iPhone app through GitHub | Done in 1.4.0 | Public repository Rocklerx/HomeOps; GitHub Actions builds the unsigned IPA on a free macOS runner; Sideloadly signs and installs it with a free Apple ID (renew every 7 days) |

## Added in 1.4.0 (owner's list, 30 Nov 2026)

| Requirement | Status | Notes |
|---|---|---|
| 1. Fully clear glass: icons and labels hard to read; a small, unnoticeable Gaussian blur only behind them | Done | Soft-edged 2 px blur (+10 % darker, lighter in the light theme) behind each tab's icon and label, inside the glass shader; fades out towards Tinted. Impeller pixel tests (blurred behind a label, sharp between tabs); emulator screenshots |
| 2. Apple TV on/off button | Done, needs the owner's Home Assistant | Power button on the Apple TV card and in "Today"; media_player turn_on/turn_off, then the remote's wakeup/suspend; "confirmed" only by the reported state. Tests against the stand-in; emulator |
| 3. More bulb colours, or a way to add colours | Done | Whites within the bulb's range, 12 colours, My colours (picker, synced, hold to remove); also in scene steps. Tests; emulator |
| 4. Declutter the start page a little (keep what is needed) | Done | Servers summary instead of the meters and server grid; "All clear" card only when something needs attention; quick actions in one row; nothing removed (the meters moved to Servers) |
| 5. Apple-style clock and calendar on the start page without taking space | Done | Small analog clock (ticking, tap = night clock) and calendar (tap = month and events) inside the "Today" card where the date was; switch in Settings → Display → Start page |
| 6. Server meters on the Servers page; on the start page only a summary that opens the Servers page | Done | Servers page: all-servers meters + a meter card per server with its menu; list as a toggle. Start page: one line per server, tap = that server, card = Servers page |
| 7. Easy scene triggers (time or other ways) | Done | "When it runs": time or sunrise / sunset ± minutes, days, remind (Run button) or run by itself (never for scenes that ask first; HomeOps must be open on a device) |
| 7b. Message customisation is overwhelming: make it easy if possible, or leave it | Left as it is | The scene times are the simple way for scenes; the message rules were not changed (owner: "or leave it be") |
| 8. Version in the APK name | Done | `HomeOps-Android-1.4.0.apk` |
| 9. The website | Done | https://rocklerx.github.io/HomeOps/ (GitHub Pages, plain HTML/CSS, no trackers); anonymous fetch checked |
| 10. Public GitHub repository, and the iPhone app | Done | https://github.com/Rocklerx/HomeOps; iPhone IPA built by GitHub Actions; release v1.4.0 with all files. Not tested on an iPhone |

## Added in 1.5.0 (owner's list, 30 Nov 2026 evening)

| Requirement | Status | Notes |
|---|---|---|
| 1. Mount button for the external HDD, doing the work in the background | Done, needs sudo on for that server | Reads the server's own fstab line, checks the device is there, `mount <mount point>` with sudo under a lock, then checks the fstab drive is what got mounted; Not detected / Retry / Details; "Why?" (journal); safe unmount (nothing forced, refused while used); offers to restart containers that use it. Never repairs or formats. Unit tests + lab test with an image file in the lab's fstab; not tried on homeserver2 |
| 2. Smooth second hand | Done | The analog clock sweeps (one step per second with Reduce motion) |
| 3. No recent activity on the start page | Done | It stays on the Activity page |
| 4. Now playing card for the Apple TV, like the Echo | Done, needs the owner's Home Assistant | Artwork, title, series SxEy / artist, app, progress, transport buttons. Tests against the stand-in; emulator |
| 5. Apple TV volume, like the Echo | Done | Slider when the Apple TV reports its volume, else − / + (player volume step or the remote's keys); works only where the Apple TV controls the TV / sound bar (HDMI-CEC) or a HomePod |
| 6. Shortcut to Settings → Remotes and Devices → Bluetooth, minimum clicks | Done, needs one recording | One tap after recording the way once (Settings is opened at its top first). Not tried on a real Apple TV; a tvOS update may need a new recording |
| 7. As many Apple TV remote controls as possible | Done | Arrows, OK (hold), Back, TV, Control Center, play/pause, skip ±10 s, previous/next, top menu, volume, power |
| 8. Messages: hideable upcoming and history with a drop-down, swipe to dismiss | Done | Folded Upcoming / History, kind + period drop-downs, grouped by day; swipe = Dismiss (Skip for important ones) with Undo. Android notifications unchanged (important ones stay until answered) |
| 9. No separate Weather page in the navigation; open it from the Overview | Done | Weather from the weather line in "Today", with a back arrow |
| 10. More graphical server lines (CPU, RAM, disk, temperature) on the Overview | Done | LED mini meters with the numbers |
| 11. Smaller medicine log, joined with the daily card | Done | One row of chips in "Today" (own small card only if "Today" is off) |
| 12. Add / edit medicine logs on past dates | Done | History → tap a day (or Another day): tick doses, set the time; synced |
| 13. 12-hour clock | Done | Everywhere, incl. time pickers; Settings → Display → 24-hour clock |
| 14. Calendar shows events: dots on days, details on tap | Done, needs Google Calendar connected | Calendar page: dots (up to 3), the day's events, details |
| 15. Status bar gets the navbar's softening on Clear glass | Done | `GlassSurface(legible: true)`; Impeller pixel test |
| 16. Softer, lighter blur | Done | 7×7 samples half a sigma apart, 1.2 px, tone −6 % / +7 %; Impeller pixel test (smooth ramp) |
| 17. Navigation order; Services deprioritised | Done | Tabs Overview · Home · Servers · Files · More; sidebar/More: Terminal, Monitoring, Docker, Activity, Services, Settings |
| 18. Messages only from the bell | Done | Not in the menu; back arrow to where it was opened |
| 19. Fully functional calendar: add events, synced with Google Calendar | Done, needs the owner's Google Cloud step + "Allow changes" | Add / edit / delete in the primary Google Calendar (scope calendar.events); repeating events: this occurrence only. Tests with a stand-in Calendar API |
| 20. Why no Google sync on the iPhone; what to use | Done | The iPhone build had no Google settings; now from encrypted GitHub secrets; sign-in inside HomeOps (SFSafariViewController + loopback). Same encrypted Drive sync. Not tested on an iPhone |
| 21. Sync Medications from the iPhone's Health app into HomeOps | Done, experimental | Read-only HealthKit Medications (iOS 26): taken doses of linked medicines go into the medicine log (synced). Separate "health-test" IPA with the HealthKit permission; not tested on an iPhone, may not survive sideloading |
| 22. Sleep tracker from Apple Health in the daily card | Done, experimental | Last night in "Today", Sleep page with stages and 14 nights; synced. Same limits as 21 |

## Fixed in 1.5.1 (owner's findings with 1.5.0, 1 Dec 2026)

| Finding | Status | Notes |
|---|---|---|
| "If i click connect in apple health the app closes" | Fixed (not tried on an iPhone) | HealthKit is called only when the installed copy has the Health permission (provisioning profile); sleep and medications asked in two separate steps, each from the main thread; the medication dose type is no longer in the normal permission request; a step that closes HomeOps is remembered and not repeated by itself (medications left out, "Try medications again"). Tests with a stand-in channel |
| Neptune: the TV stayed on the Home screen while the app said it opened | Fixed | The Apple TV names the app that last played, so the old name looked like "already open" and nothing was sent. Now the request is always sent. Test with the owner's case (old name on the Home screen); emulator S17 |
| YouTube opened on the TV but the app said "could not be opened" | Fixed | An app that is not reported is "sent" (blue line), not an error; errors only when Home Assistant refuses or cannot reach the Apple TV. Tests; emulator S17 with a stand-in that reports nothing |
| Record the way: Settings opened on the TV but the app said "Settings is not opened" | Fixed (not tried on the real Apple TV) | Settings is never reported: HomeOps opens it, presses Back a few times, opens it again on its list, goes to the top row; the recording shows "Start here" in case the TV is elsewhere; the one-tap Bluetooth button uses the same steps (Back presses from the recorded way's depth). Tests; emulator S17 |
| Good morning, Take a break, Good night, Remember to eat dinner not as notifications but in or instead of the greeting; Take a break removed | Done | The four are greetings of "Today" (in place of "Good afternoon", up to 3 hours, with the day's summary); no message, no notification; Take a break deleted (synced); an automatic scene run of Good morning / Good night stays as its own scene time; "Show in the greeting" for any message at set times. Tests; emulator S17 (no Take a break, the four shown as greetings in Rules, "Remember to eat dinner" as the greeting of "Today" at 8:02 PM) |
| Replace the rarely used "Add server" button at the top of Overview with something frequent | Done in 1.6.0 | The owner chose the round user picture with its menu (1.6.0 item 10); Add server is in that menu and on the Servers page |

## Added and fixed in 1.6.0 (owner's list, 1-2 Dec 2026)

| Item | Status | Notes |
|---|---|---|
| 1. Apple Health said the copy was installed without the permission, although the -health-test file was installed | Fixed (not tried on an iPhone) | The app reads its own code-signature entitlements (and the embedded profile) and shows "Checked on this iPhone: ..."; Connect is never blocked ("Try Connect anyway"; a missing entitlement is an error, not a crash). Likely cause: Sideloadly with a free Apple ID signs without HealthKit. Tests with binary-wrapped samples |
| 2. Apple TV recording did "many random things" | Fixed (not tried on the real Apple TV) | Only two steps before recording: open Settings, Up x12 (wake first if asleep). No Back presses, no second launch. The Bluetooth button = the same + exactly the recorded way. Tests; emulator S17 with the stand-in set to report nothing like his Apple TV (Settings opened once, Up x12 once, 0 Back presses, the way saved and sent by the Bluetooth button) |
| 3. Medicines: hide 3-5 s after logging, show from 06:00 / 19:00, reset at 2:00 AM | Done | Shown from the slot's time (synced, changeable) until logged; logged dose gone after 4 s; no row when nothing is due; the medicine day starts 2:00 AM; the night reminder open until 2:00 AM; history in More -> Medicines. Tests (medicine day, show times, next change, night reminder); emulator S16 |
| 4. Night clock showed the tab bar | Fixed | Opened on the root navigator, above the tab bar and the sidebar. Emulator S18 |
| 5. Google Tasks did not show; task reminders opened the calendar | Fixed | Tasks card on the Calendar page (overdue, today, later, no date; read only, link to Google Tasks); the day's tasks under its events; task reminders open the tasks. Tests; emulator S18 |
| 6. Tab bar softening too wide around the other icons | Fixed | The shader softens a circle around each icon and a capsule as wide as each label, and leaves out the selected tab. Impeller pixel test |
| 7. Arrange the tab bar | Done | Settings -> Layout (and "Arrange pages" in the user menu): order, 2-5 tabs, More, sidebar; synced. Tests; emulator S18 (Music moved into the tab bar) |
| 8. Arrange each page's parts | Done | Start page (today, attention, servers, actions, apps) and Home (scenes, devices, groups, Echo, Apple TV); parts can be hidden. Tests |
| 9. Users: admin with id + password, guests with customised access, Google data never to the guest | Done | Perm catalogue; guest preset = the owner's list; PBKDF2-SHA256 hash only; pages a user may not see are never built; scene pages (Good morning, Status, night clock) also follow the user; notifications off for a user without messages; the music stops for a user without music. Tests (service, UI, scene pages guest vs admin); emulator S18 |
| 10. Round profile picture where Add server was, with switch user, user settings, log out | Done | UserMenuButton: switch user, users / my picture, add server, arrange pages, settings, log out. Tests; emulator S18 |
| 11. Landscape sidebar background gradient | Fixed | The colour blobs behind the sidebar are gone |
| 12. Colour modes tinted the backgrounds | Fixed | Dark: brightness floor (backgrounds stay black, text and icons in colour); light: paper and ink; full colour dark unchanged; full colour light with a colour wash on cards. Test |
| 13. Apple Music style player for Navidrome, speakers Echo / Apple TV / others | Done (not tried with the real Navidrome or speakers) | Subsonic API with token sign-in; library, search, favourites, mini and full player, Up Next, shuffle, repeat, volume, played reports, queue kept on the device; speakers through Home Assistant (play_media), Echo by Bluetooth (select_source with this device's name), back to "Local Speaker". Tests with a stand-in Navidrome and Home Assistant; emulator S18 with a stand-in Navidrome and real playback |
| 14. A website like WhatsApp Web | Done (not tried through a real Tailscale Serve) | HomeOps Web: served by the Windows app on 127.0.0.1, shared with the owner's tailnet by Tailscale Serve, Tailscale logins mapped to HomeOps users; start page, Home, Music, medicines. Off by default; 401 without Tailscale identity, 403 for unknown logins; strict CSP; changes only from the page itself. Tests |
| 15. Ideas for voice control | In the 1.6.0 report | |
| Found in 1.6.0 testing: the message bar at the bottom ("... · Open") never closed | Fixed | A bar with a button stays in this Flutter version unless told otherwise (`persist: false` now): 5 s, 10 s when important; the Files "downloaded" bar 6 s. Widget test; on the emulator the bar no longer covers the page (second run) |
| Found in 1.6.0 testing: on a phone, More -> Medicines from Overview seemed to do nothing | Fixed | The history opened below the More page; a page opened from the More page now closes it. Widget test; emulator S16 (history from More, a past day filled in) |
| Found in 1.6.0 testing: the full music player showed the page behind it (Android emulator, Impeller on OpenGL ES) | Fixed | That GPU cannot run Impeller's gradient shader, and the blur layer stood over a cover that had not loaded: now a plain black fill, the blur only over a loaded cover, a plain darkening. "Close the player" is its own small button for screen readers. Widget test; emulator S19 (solid black player) |
| Found in 1.6.0 testing: a cancelled download could be reported as failed on Windows | Fixed | Another program (a virus scanner) can hold the new `.part` file for a moment; its removal now tries again for up to 3 s and the outcome stays "cancelled". Lab test |

## Added and fixed in 1.7.0 (owner's list, 5 Dec 2026)

| Item | Status | Notes |
|---|---|---|
| 1. Apple TV way: Home not recorded; a new way not saved (old one stays); a Reset button; 1 s wait after OK, Home, Back | Fixed (not tried on the real Apple TV) | Cause: ways over 30 steps were refused without a message. Now up to 80 steps and a refusal says why; Home and Top menu recorded; Reset (asks first) deletes the way on all devices; playback waits 1 s after OK, Menu, Home, Top menu. Tests |
| 2. Music stopped after each song, the next did not start | Fixed (not tried with the real Navidrome) | The system player holds the whole queue (just_audio + audio_service on Android, iPhone, browser; a Dart queue on Windows) and goes on by itself, also locked. Tests with a stand-in Navidrome |
| 3. OS media controls (lock screen, notification panel, ...) | Done (not tried on a real phone) | audio_service media session: play, pause, next, previous, progress bar, headset buttons; the volume is the phone's own. Emulator (Android 11, release code): the buttons in the notification panel, Quick Settings (with the progress bar) and on the lock screen, each tried (S22, S22b) |
| 4. The speaker button like the native player | Done (not tried on a real phone) | The system picker: Android 14+ output switcher, 12-13 media output dialog, 11 Settings panel, older Bluetooth settings; iPhone AVRoutePickerView (AirPlay, Bluetooth); Windows sound settings; the Home Assistant list and Echo by Bluetooth removed |
| 5. Ten app icons in Settings | Done | Settings -> Display -> App icon; Android activity aliases, iPhone alternate icons; Windows and the browser keep Classic. Tests |
| 6. More looks | Done | Nine looks (Neon unchanged, checked value by value), each dark and light, optional soft light behind the pages; contrast test in every look |
| 7. The website = this app 1:1 in any browser, sign-in for the admin, mobile / tablet / desktop UI, core on C1 | Done (Tailscale Serve and the owner's data not tried: they need his sudo and his Connect) | Flutter web build of the app served by a Dart core on C1 (Docker, 127.0.0.1:47900, restarts by itself); sign-in with the admin's PBKDF2 hash, fail-closed; SSH relay and Home Assistant / Navidrome proxy only to the addresses the app sent. Tests (core 11, browser path 6 incl. SSH to the lab through the relay); headless Edge locally (sign-in, desktop / tablet / phone layouts, relay); on C1 anonymous denial checked before and after the site was copied, then a stand-in sign-in |
| 8. Apple Health: "no Apple Health" in the signature | Explained (needs a paid Apple account) | Apple gives HealthKit only to apps signed with a paid developer account; the message says so now; a free Shortcuts way is offered in the report |
| Found in 1.7.0 testing: picking a look with a soft light (from Neon) or switching the light on or off made the Settings page jump back to its top | Fixed | The page's body changed its shape with the light; it is now always the same (the light paints nothing when there is none). Widget test (fails on the old code: scrolled to 323, then 0); emulator: the look in S20 run 2, the switch in S22 |
| Found in 1.7.0 testing: the music notification on Android showed the song but no buttons | Fixed | The release build's resource shrinker removed audio_service's button pictures (looked up by name), and Android leaves out a button without a picture. `keep.xml` keeps them; test (fails on the old `keep.xml`); the APK holds the 7 pictures (0 before); emulator S22 and S22b: buttons in the notification panel, Quick Settings and on the lock screen, Pause / Next / Play tried |
| Found in 1.7.0 testing: the packages of the first release run still held the removed 1.6 HomeOps Web page | Fixed | Flutter's build folders keep the files of a removed asset; the old folders were deleted and the packages built again (no `assets/web/` in the APK and the zip) |
| Found in 1.7.0 testing: a new calendar event made on today's page after 23:00 landed on the next day | Fixed | "The next full hour" after 23:00 is midnight; a new event now starts at 23:00 on the chosen day (`newEventStart`). Found because the release tests ran at 23:04; a test with fixed times now covers it |

## Added and fixed in 1.8.0 (owner's list, 6 Dec 2026; plan approved 12 Dec)

| Item | Status | Notes |
|---|---|---|
| 1. Check for updates in the app (GitHub): a newer version is downloaded and installed from inside the app | Done (a real update can only be tried with the next release) | Settings → About → Updates, and once a day if switched on. Android: the system installer; Windows: the new Setup runs after HomeOps closes and opens it again; iPhone: the release page (Sideloadly stays); HomeOps Web on the server: one button (the new core must show the sign-in's own refusal to an anonymous visit before its pages go in, else the website is stopped; lab test with the real core and with an open one). A file is kept only when its SHA-256 is in the release's `SHA256SUMS.txt` signed with the HomeOps release key (Ed25519), else it is deleted. Tests (12, none reach GitHub); emulator: "HomeOps 1.8.0 is the newest version" from GitHub (S26) |
| 2. Search in Settings | Done | A box above the tabs; a result opens its tab, scrolls to the setting and outlines it, or opens its page (message rules, Home Assistant, users, music server, downloads, weather places). Tests; emulator S26: "timeout" → Servers → Connections |
| 3. Forgot password for the admin sign-in | Done | "Forgot password?" asks for the sync passphrase, checked against the encrypted sync (offline: the copy kept on the device), then sets a new password. A device without the sync explains what to do; the website shows a hint only. Tests |
| 4. Notifications with a sound; none on the iPhone | Done (not tried on the owner's phones) | Android: new channels with the phone's notification sound, a test button and a link to the phone's settings for HomeOps. iPhone: notifications from HomeOps, checked when iOS lets the app run in the background (at most every 20 minutes; not instant). Emulator S24: both channels with the default sound, the test notification posted. Which phone is silent is still to be answered |
| 5. Sleep timer for music | Done | 15, 30, 45 minutes, 1 hour, 1 hour 30 minutes or the end of this song; the playing song finishes before the music stops (owner's rule), no fade. Tests; emulator S24 |
| 6. Downloading music must not grow the app's size | Done | Downloads go to the app's data folder (Settings → Apps shows them as data, not app size), are left out of backups and are listed on Music → Downloaded; original or smaller files. Tests; emulator S24: an album downloaded, "3 songs · 281 KB" |
| 7. Notification when a Home Assistant device goes offline | Done (not tried with the real Home Assistant) | A message after a device has been offline for 5 minutes (the rule "A home device is offline" in Messages → Rules, added to the default rules). Tests with a stand-in Home Assistant |
| 8. CarPlay | Not done | The owner: "skip carplay for now" |
| 9. Terminal: select all, copy and paste did not work properly, no cursor | Done (not tried on a real phone) | A visible cursor; Select all, Copy, Paste on the toolbar and in the menu after touch and hold or a double tap; a tap on the command line moves the cursor there; a tap brings the keyboard back; Ctrl+C copies when text is selected, otherwise stops the program; pasted line breaks are sent as Enter, more than one line asks first. Tests; emulator S23 and S28 with real finger touches: touch and hold → Copy → Paste arrived on the lab, a tap moved the cursor (the typed command came out right on the lab), the keyboard came back |
| Found in 1.8.0 testing: a quick double tap selected the word but showed no menu | Fixed | xterm selects the word of a double tap whose second tap is shorter than 100 ms only when the finger lifts, after the terminal page had already decided "no selection"; the page now decides after the terminal's own gestures. Widget test (fails on the old code); emulator S28 |
| Found before publishing 1.8.0: the Windows user name inside the Android and Windows packages (build paths kept by the compilers; also in 1.7.0 and earlier) | Fixed for 1.8.0 | The release's Windows and Android packages are built from a copy of the project outside the user folder; a scan of every file inside the release files finds no private value (docs/BUILDING.md, "Build paths") |
| Found in 1.8.0 testing: three download tests failed on Windows with "file in use" (errno 32) | Fixed | Deleting or renaming a just-written file can meet a scanner's lock on Windows; deletes and renames now try again for up to 3 seconds. The tests pass with the temporary folder on the other drive too |

## Terminal

| Requirement | Status | Notes |
|---|---|---|
| Real PTY shell | Done | Integration test (`/dev/pts`, Ctrl+C, UTF-8, resize) |
| Tabs | Done | Integration test (two tabs on one connection) |
| Resizing | Done | Integration test (`stty size`) |
| Copy and paste, full screen | Done | Since 1.8.0: widget tests (toolbar, keys, right-click, touch and hold, double tap) and emulator checks with real finger touches; multi-line paste asks for confirmation |

## Files (SFTP)

| Requirement | Status | Notes |
|---|---|---|
| Browse, create, rename, copy, move, delete, permissions, search | Done | Integration test |
| Large files streamed, with cancellation | Done | 48 MiB SHA-256 round trip; cancel leaves no partial files |
| Overwrite and delete confirmations | Done (not auto-tested) | Confirmation dialogs in the UI; the services refuse to overwrite unless told to (integration test) |
| Warnings for system paths | Done | Unit tests; protected top-level folders cannot be deleted (integration test) |
| Text editing | Done | Atomic save, permissions kept, conflict detection, CRLF kept, binary refused |

## Navigation and UI

| Requirement | Status | Notes |
|---|---|---|
| Desktop sidebar: Overview, Servers, Services, Docker, Terminal, Files, Monitoring, Activity, Settings | Done | Widget test |
| Mobile: Overview, Home, Servers, Services, More (since 1.3) | Done | Widget test (glass tab bar since 1.2.1) |
| Server tabs: Overview, Hardware, Storage, Network, Backups (1.3), Services, Docker, Terminal, Files | Done | `ServerTab` in `server_detail_screen.dart` |
| Status never by colour alone | Done | Icon + text label everywhere (widget test checks the labels) |

## Security

| Requirement | Status | Notes |
|---|---|---|
| OS secure storage for credentials | Done | DPAPI / Android Keystore / iOS Keychain via flutter_secure_storage |
| Host key approval on first use, changed keys blocked | Done | Unit, widget and integration tests |
| No plaintext credentials in SQLite or logs | Done | Database and security tests; test log scanned for the lab passwords |
| Local activity log | Done | Connection, security, Docker, service and file events |
| sudo password never on the command line | Done | Integration test checks `ps` output |
| Android app data excluded from backups | Done | `allowBackup=false` and data extraction rules |

## Testing

| Requirement | Status | Notes |
|---|---|---|
| Mock servers or controlled test environment | Done | Disposable WSL lab (`testlab/`) |
| No claims of real-server testing | Done | Your servers were not contacted (stated in `docs/TESTING.md`) |
| Tests passed / failed reported | Done | 1.3.1: 295 passed, 0 failed, 2 skipped (Impeller-only pixel tests, passed separately); 1.3.0: 290 passed, 0 failed, 1 skipped (Impeller-only pixel test, passed separately) (`docs/TESTING.md`) |
