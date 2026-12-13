# Development log

Chronological record of the HomeOps 1.0.0 build on the development PC
(a Windows 11 laptop without administrator rights, Developer Mode off,
about 7-16 GB free disk space).

## 1. Environment

- No Flutter, Dart, Visual Studio or Android SDK was installed. Available:
  JDK 25, Python 3.13, Git, adb, WSL 2.
- The user account cannot elevate, so nothing could be installed
  system-wide. Everything was set up in a private toolchain folder
  (`%USERPROFILE%\homeops-toolchain`).
- Flutter 3.50.1 (Dart 3.14.0) was installed with a sparse, shallow git
  clone to save disk space.

## 2. Toolchain workarounds

| Problem | Resolution |
|---|---|
| `flutter pub get` failed: "Building with plugins requires symlink support" (Developer Mode off, error 1314) | Patched `flutter_tools` to create directory junctions instead of symlinks for plugin links |
| No Visual Studio, cannot install it | Portable MSVC 14.44 + Windows SDK 26100 (portable-msvc.py), CMake, Ninja, a `vswhere` stand-in, and a Ninja-based build script (`scripts\build_windows.bat`) |
| `flutter_secure_storage_windows` needs `atlstr.h` | Added the ATL package to the portable MSVC |
| Ninja: `flutter_windows.dll.lib` "missing and no known rule to make it" | Build `flutter_assemble` first; drop the stale `unpack_windows` stamp after Flutter regenerates its ephemeral folder |
| Android SDK licence prompt could not be answered through a cmd pipe | Feed the answers from a file (`sdkmanager --licenses < yes.txt`) |
| Inno Setup site not reachable by DNS from this network | Official installer from the Inno Setup GitHub release, SHA-256 checked, installed in portable mode |

The Android SDK licences were accepted on your behalf as part of installing
the SDK, which is a normal step of building any Android app.

## 3. Test environment

- Real servers were not touched. Instead a separate WSL 2 distribution,
  `HomeOpsTestLab`, was created from the official Ubuntu Base 24.04.5 image
  (SHA-256 verified) with OpenSSH 9.6, systemd, Docker 29, three test users,
  a demo systemd unit and three demo containers. The user's own WSL
  distributions were not modified.
- Real command output (`/proc`, `df`, `docker ps/inspect/stats`,
  `systemctl`) was captured from the lab as fixtures for the parser tests.
- During development the lab's sshd and the demo web container were
  re-bound from all interfaces to `127.0.0.1` because the lab uses weak test
  passwords.

## 4. Decisions

| Topic | Choice | Reason |
|---|---|---|
| UI toolkit | Flutter 3.50 with `material_ui` | One code base for Windows, Android and iOS |
| SSH | dartssh2 4.2 | Pure Dart, supports PTY shells, SFTP, Ed25519/RSA/ECDSA keys |
| Terminal | xterm.dart 4.0 | Full VT emulation, alternate screen, selection |
| Database | `sqlite3` 3.9 with hand-written repositories | No code generation; works on all three platforms |
| Secrets | flutter_secure_storage 11 | DPAPI / Android Keystore / iOS Keychain |
| State | Riverpod 3 | Simple provider overrides for tests |
| Navigation | One navigator per section | Keeps each section's place when switching |
| Docker | `docker` CLI over SSH | No socket forwarding; works with the user's existing permissions |
| Monitoring | One `/proc` + `/sys` shell script per poll on the shared connection | No agent; minimal load |
| Host keys | Trust on first use with explicit approval; changed keys blocked | Required by the specification |
| sudo | Password on stdin (`sudo -S`) | Never visible in process lists or logs |
| Fonts | JetBrains Mono bundled (OFL); Michroma (OFL) for metric titles; Inter 4.1 (OFL) as the interface font on Windows/Android, the system SF Pro on iOS/macOS (1.2.1) | No network font loading. SF Pro may not be embedded in non-Apple apps (Apple's licence), so it is not bundled |
| Liquid Glass (1.2.1) | Own `BackdropFilter` glass, no package | Small, no dependency; the phone bar blurs the page that scrolls under it, the sidebar only tints (cheaper; only a still background is behind it) |
| Windows installer | Inno Setup, per-user | Installs without administrator rights |

## 5. Bugs found by testing and fixed

| Found by | Problem | Fix |
|---|---|---|
| Lab fixtures | Docker `inspect` template failed with "map has no entry for key Health" for containers without a health check | Template uses `index .State "Health"` |
| Lab fixtures | Monitoring script error on systems without a device tree; WSL internal mounts listed as disks | Guarded the read; filtered WSL mounts |
| Unit tests | `Validators.isHost` accepted strings like `999.1.1.1.1.` | Digit-and-dot strings must be valid IPv4 |
| Integration tests | **Docker and systemd refresh never completed**: `whenComplete(() => _inFlight.remove(key))` returned the in-flight future itself, so the future waited for itself | Callback no longer returns the removed future |
| Integration tests | SFTP transfers ran at about 0.7 MB/s | dartssh2 preferred AES-GCM, which is very slow in Dart; HomeOps now prefers chacha20-poly1305 (about 14-18 MB/s measured) |
| Widget tests | App shell used Riverpod `ref` in `dispose()` (error when the app is torn down) | Services kept in a field |
| Widget tests | Drop-down fields could overflow on phone-width screens | `isExpanded` and ellipsis |
| Review | Live Docker log follow did not use sudo for servers with "sudo with password" | Password passed on stdin as for other commands |
| Android emulator, app UI (1.0.0) | Mobile manifest lacked a Wi-Fi multicast lock, so mDNS replies were dropped | `homeops/multicast` method channel holds a `WifiManager.MulticastLock` while browsing |
| Android emulator, app UI (1.0.0) | **Terminal repeated fast-typed characters** (`whoami` arrived as `whhohoami`). xterm 4.0.0's input widget diffs each platform update against a fixed base text and then resets it; a key that reaches the platform before the reset is sent again. Reproduced in a widget test | `TerminalTextInput` (own soft-keyboard client on Flutter's delta model) plus `TerminalView(hardwareKeyboardOnly: true)`; fixed in 1.0.1 |
| Code review of the same screen | Ctrl/Alt latched on the extra-keys bar did not apply to soft-keyboard letters | Applied to the next soft-keyboard character (`applyTerminalModifiers`) |
| Windows UI test through window messages (1.0.1) | Text that arrives without a key press (input methods, emoji picker) was dropped: the Windows engine refused the text-input client ("view ID is null") | The client passes `viewId` of its window |
| APK check before release (1.1.0) | The "ARM-only" APK still contained `lib/x86_64/libdartjni.so`: the Flutter Gradle plugin fills `abiFilters` with all of its CPU types, so the jni plugin's library was packaged for x86_64 | `android/app/build.gradle.kts` replaces the list with the CPU types given to `flutter build apk --target-platform`; `make_release.ps1` refuses an APK with x86_64 code |
| Widget tests (1.2.0) | The row of five LED meters on the server dashboard overflowed by 2 px with wide digits; long medicine names overflowed their chip | Meters share the width and shrink their labels; chip text is ellipsized |
| Design review (1.2.0) | On Android, HomeOps can be frozen in the background while the user signs in to Google in the browser, so the one-time redirect would wait | The streaming notification service also keeps HomeOps awake while it waits for the Google sign-in |
| Build (1.3.0) | flutter_local_notifications 23 compiles against Android SDK 37; `sdkmanager` found no `platforms;android-37` | Since API 37 the platform packages carry a minor version: installed `platforms;android-37.0` |
| Code review (1.3.0) | Right after a start, before any server was checked, the server-offline rule closed open "offline" messages as "back online" | No server checked yet = no news; open messages stay |
| Code review (1.3.0) | Two devices that see the same server go offline at slightly different times would each create a message | A device reuses the open message for the same servers |
| Code review (1.3.0) | With both Home Assistant addresses answering, the unencrypted home Wi-Fi one could win the race | Tailscale is preferred when it answers within 1.5 s |
| Android emulator, app UI (1.3.0) | The device tiles on the Home page were one merged block for screen readers: a single socket could not be switched with TalkBack (nor by the test). The bell's name was only the badge number ("1") | Each tile is one button "Socket 2, OFF[, essential][, Switching on… / On (confirmed)]"; the bell says "1 message waiting" (widget test) |
| Widget test (1.3.0) | The whole sidebar was missing from the screen-reader tree (the pages' route barriers hid what was drawn before them; also in 1.2.1), and the icon-only sidebar had no names | The page area is its own semantics container; sidebar items are buttons with name and selected state |
| Widget test (1.3.0) | "All sockets: 2 of 4 on [On] [Off]" overflowed the Devices heading by 39 px on a 420-point phone | Moved under the heading; wraps |
| Lab test, full run (1.3.0) | A socket write error that arrived after a connection ended (closed while a keep-alive was written) surfaced as an unhandled error ("test failed after it had already completed"; the same test passed when run again) | The SSH socket's end is handled and logged (`connection_manager.dart`) |
| Android emulator, app UI (1.3.0) | After Undo ("Undone: everything is back as before"), closing the Good night sheet still opened the night clock | The page a scene asks for opens when its sheet closes, but not after Undo; a page asked for after the sheet was hidden opens at once (widget test) |
| Owner on his phone (1.3.0) | Liquid Glass at Clear showed a still "reflection" instead of what passes behind the bar. Flutter 3.47 made Impeller's OpenGL ES backend store pictures top-down; the shader still flipped them on OpenGL ES, so the bar showed the top of the screen, mirrored. The pixel test missed it: its glass sat in the vertical middle (where a mirror looks the same) and the test PC does not draw with OpenGL ES | The flip is only used where `IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED` is not defined (Flutter's guard for releases that still need it). New pixel test with the bar near the bottom; on the OpenGL ES emulator the bar now changes with the page behind it (screenshots compared) |
| Owner (1.3.0) | "Reduce transparency" left the bar about 25 % see-through at the top (a gradient from 75 % to 94 % opacity) | One opaque colour (widget test) |
| Widget test (1.3.1) | The new Settings tabs went off the right edge of a narrow phone with large text | On phones the five tabs share the width and their labels shrink |
| Test scripts (1.3.1) | Since 29 November the owner uses HomeOps on this PC. The Windows smoke test would start a test build on his data (and so monitor his servers); the installer test would replace his installation and then delete `%APPDATA%\HomeOps`, his data | Both now skip when his HomeOps is installed, running or has data on the PC. Found before any harm: the smoke test only failed to start because his HomeOps was open, and the installer test had not run yet |
| Toolchain (1.3.1) | `git grep` in the Flutter SDK (a partial clone) began downloading every missing file from GitHub | Stopped within a minute (C: unchanged). The Flutter clone is never searched with git; its files on disk are searched instead |

## 6. Test results

See [docs/TESTING.md](docs/TESTING.md): 1.6.0: 423 automated tests, 415
passing and 8 skipped (pixel tests of the glass shader that need the
Impeller renderer; they pass with `--enable-impeller`), including 49
integration tests against the lab. In 1.3.1 (297 tests) they covered,
among others, 44 integration tests against the lab, the stream server for "Play in VLC", the
sync encryption (with the RFC 9106 Argon2id test vector), sync between two
simulated devices, Google sign-in, Drive, Calendar and Tasks against local
stand-ins, the companion rules with a movable clock, Home Assistant against a
stand-in (confirmed actions, scenes, Undo), the backup checks, the medicine
log and the neon screens.

## 7. Version 1.3.0 (28 November 2026)

- Built from the owner's 9 requests and the approved plan
  (`docs/PLAN_1.3.md`, decisions D1-D14).
- Packages added: flutter_local_notifications 23.0.4, timezone 0.11.2,
  workmanager 0.10.10 (all free). Android needed core library desugaring
  and compile SDK 37.
- Smart home through Home Assistant (free) because HomeMate, Alexa and the
  Apple TV have no public interface HomeOps could use; HomeMate devices
  must move to Smart Life for Home Assistant's Tuya integration.
- Rejected: third-party Liquid Glass packages (own shader instead), the
  "exact alarm" permission (inexact scheduled notifications are enough),
  Alexa routines for the sockets (no real state), Home Assistant reachable
  from the internet.
- The real Home Assistant, Echo, Apple TV, HomeMate devices, Google
  Calendar/Tasks and the owner's backups could not be used from this PC;
  they were replaced by stand-ins in the tests.
- On 28 November at 20:50 the USB drive D: stalled under the emulator's
  disk writes ("Delayed Write Failed"). Since then the emulator's writable
  disks are put on C: and deleted after each run.
- 1.3 was tested on the Android 11 emulator only. The Android 9 emulator
  image stopped booting on this PC: it restarts before Android loads
  because its first stage cannot find the `/vendor` disk. That happened
  with and without the size option and without the extra cache disk. The
  Fire HD 10 Plus (Android 9) is the first Android 9 test of 1.3.

## 7a. Version 1.3.1 (30 November 2026)

- The owner's feedback on 1.3.0: Settings in five tabs; sliding along the
  phone tab bar (the item under the finger opens when it is lifted, also
  after touch and hold); the Liquid Glass fixes above; a click by click
  guide for the smart home (`docs/CONNECT_HOME_DEVICES.md`); an explanation
  of a free iPhone build (GitHub Actions + Sideloadly, not set up yet).
- No new packages, no database change.
- The Windows build is no longer started on the development PC (the
  owner's own HomeOps and data are there now); it is covered by the
  automated tests and by the build itself.

## 7b. Version 1.4.0 (30 November 2026)

- The owner's list from the night of 30 November:
  - Clear glass: a small soft-edged blur (and 10-12 % tone shift) of the
    page behind each tab's icon and label only, inside the refraction
    shader (5 x 5 Gaussian taps, 6 more uniforms); it fades out towards
    Tinted. Pixel tests with Impeller: blurred behind a label, sharp between
    tabs and outside the bar.
  - Apple TV on/off: `media_player.turn_on` / `turn_off` (Home Assistant
    passes them to pyatv's power control), then the remote's `wakeup` /
    `suspend` if no new state was reported; confirmed only by the reported
    state. Home Assistant's FAQ still says on/off only changes Home
    Assistant's state; its current code (media_player.py) sends the power
    command when the Apple TV is paired for it, and remote.turn_on/off only
    connect/disconnect.
  - Light colours: `k:<kelvin>` and `rgb:<hex>` specs next to warm / cool /
    red, clamped to the bulb's `min/max_color_temp_kelvin`; a white on a
    colour-only bulb is sent as the colour of that white; saved colours in
    the synced shared setting `home.light_colors`.
  - Start page: clock and calendar inside "Today", servers summary instead of
    the meters and server grid, "All clear" card only when needed, quick
    actions in one row. The meters (all servers + server cards with their
    menu) are now the Servers page; the list is a toggle.
  - Scene times: companion "scheduled" rules with `scene` (as the default
    Good morning / Good night rules), plus `sun` (sunrise / sunset from the
    main place's forecast) with `offset`, and `auto` (run by itself, never
    for scenes that ask first; only while the app is in front, within 10
    minutes of the time).
  - APK named `HomeOps-Android-<version>.apk`.
  - GitHub: public repository Rocklerx/HomeOps (the workspace-root
    repository the owner's Kiro source control had created); iPhone IPA by
    GitHub Actions (`.github/workflows/ios.yml`, actions pinned by commit);
    website on GitHub Pages (`website/`, `.github/workflows/pages.yml`).
    Private data (the project log, the 1.3 plan, user-name paths, Google
    client files, the signing key) is kept out of git; every push runs a
    privacy scan first.
- No new packages, no database change (two new settings keys).

## 7c. Version 1.5.0 (1 December 2026)

- The owner's list from the evening of 30 November (after trying 1.4.0):
  - Mount button (`services/storage/drive_service.dart`): a read-only probe
    (the server's fstab line for the mount point, `/dev/disk/by-uuid`,
    `mountpoint`, `findmnt -P`, `df -P -B1`), then `mount -v -- <mount
    point>` through the existing sudo path under `flock` in `/run/lock`,
    then the probe again: success only when the fstab UUID (or device) is
    what is mounted. Unmount only after `fuser -m` / `lsof` find nothing and
    no running container has a bind mount there; never `-f` / `-l`. Never
    ntfsfix / fsck / mkfs. Rejected: a root-owned helper script with a
    sudoers rule (it installs something on the server). Tested in the lab
    with an image file in the lab's fstab.
  - Apple TV: now playing from the media player's attributes (series,
    season, episode, duration, position extrapolated between reports);
    volume via `volume_set` (slider) or `volume_up/down` / the remote's
    volume keys; a remote sheet sending only allow-listed keys through
    `remote.send_command` (`hold_secs`, `num_repeats`). Bluetooth shortcut:
    `play_media` (type `app`, `com.apple.TVSettings`), Menu until the Apple
    TV reports Settings closed, open again, Up x 8, then a key path the owner
    records once (synced shared setting). Rejected: a hard-coded path
    (Settings order differs between tvOS versions).
  - Calendar page with Google Calendar writes: scope `calendar.events`
    (instead of `calendar.events.readonly`), POST / PATCH (only the shown
    fields, explicit nulls when switching all-day / timed) / DELETE (410 =
    already gone); month pages cached in `google_cache` as `calendar:yyyy-MM`.
  - Messages: Dismissible cards with Undo (`CompanionService.restore`
    stamps the old state anew so sync takes it); folded sections.
  - Navigation: `AppSection.navOrder`, `mobilePrimary`, `hidden` (Weather,
    Messages, Calendar) with a back arrow to the page they were opened from;
    hidden sections run with `TickerMode` off.
  - 12-hour clock: `Fmt.use24h` + helpers; every displayed time goes through
    them.
  - Glass: the label blur uses 7 x 7 taps half a sigma apart (1.2 px); the
    floating status line uses it over its whole text line.
  - Apple Health (experimental): a Flutter plugin class in `AppDelegate.swift`
    (channel `homeops/health`): sleep via `HKSampleQuery` on
    `sleepAnalysis`; Medications (iOS 26) via
    `HKUserAnnotatedMedicationQueryDescriptor` and `HKSampleQuery` on
    `HKObjectType.medicationDoseEventType()`, per-object authorization. API
    names were checked against Apple's documentation JSON. The CI makes a
    second IPA with an ad-hoc signature carrying the HealthKit entitlement.
  - iPhone Google sign-in: the Google client comes from encrypted GitHub
    Actions secrets (set with a libsodium sealed box); the sign-in page opens
    in SFSafariViewController so HomeOps stays in front for its 127.0.0.1
    answer.
- A bug found by a new pixel test turned out to be the test's own
  backdrop (a ColoredBox without a child has no height in a Row); the
  shader was right.
- Found by the lab and emulator runs and fixed before the release build:
  the drive check now runs "interactive", so a server's first connection
  shows the host-key prompt instead of failing; `fuser` (psmisc) takes no
  `--` (with it, it reads no names and checks nothing), so the unmount
  script calls `fuser -m "$M"` (`$M` always starts with `/`); the Apple TV
  card says "asleep" when the Apple TV reports off / standby, even if it
  still reports its last app.
- Lab lessons: programs started in the background through `wsl.exe` are
  ended when `wsl.exe` returns (also with `setsid`), so the drive test
  keeps its lock holder and its "in use" program in a `wsl.exe` that stays
  open; the lab had neither `fuser` nor `lsof` (psmisc added to the lab).
- CI: the arm64 Macs (`macos-26`) could not be had on the night of 30
  November ("not acquired by Runner of type hosted", capacity constraints);
  the iPhone build moved to `macos-26-intel` (same macOS 26 and Xcode 26.6,
  a standard free runner). Flutter prints that it is deprecating Intel Macs,
  so this is a stopgap: back to `macos-26` once it is available again.
- No new packages, no database change (new keys in shared settings and the
  Google cache).

## 7d. Version 1.5.1 (1 December 2026)

- The owner's findings with 1.5.0, and what caused them:
  - **Apple TV app launches and the Bluetooth way.** Home Assistant's
    `app_name` / `app_id` of an Apple TV come from pyatv's "now playing"
    app: the app that last played something, not the app in front. 1.5.0
    used it as proof: an old "Neptune" counted as "already open" (nothing
    sent), and YouTube or Settings, which play nothing when they open, never
    counted as open (false errors). Now `launchApp` always sends
    `select_source`; "confirmed" only when the reported app changes to it,
    otherwise a new outcome `OpOutcome.sent` ("accepted, cannot be
    confirmed", shown in blue with →). `openTvSettingsTop` no longer waits
    for a report: wake (the power state is reported), open Settings, Back
    x6 (recording) or x(depth of the recorded way + 2, 3 to 8) for the
    shortcut, open Settings again, Up x12. The recording has "Start here".
    Possible on the real TV and not testable here: extra Backs on the Home
    screen start the screen saver; opening Settings again should end it.
  - **Apple Health Connect closed the app.** Not reproducible without an
    iPhone. Likely causes, all removed: the medication dose type in
    `requestAuthorization` (types with per-object authorization are not
    allowed there), and `requestPerObjectReadAuthorization` started from
    HealthKit's background callback queue. Now: an entitlement check from
    `embedded.mobileprovision` before any HealthKit call, sleep and
    medications as two channel calls (`authorize`, `authorizeMedications`),
    each dispatched to the main thread; a local "step" setting is written
    before each step and cleared after it, so a crash in a step is known at
    the next start and not repeated by itself.
  - **Greetings.** `params.greeting` on a message at set times: no
    `PlannedMessage` (so no message, notification or "Upcoming" entry);
    `CompanionEngine.greetingAt` picks the newest greeting whose time came
    less than 3 hours ago (yesterday's too), shown by "Today" through
    `CompanionService.greeting`. Default rules version 2: Take a break
    deleted, the four friendly defaults become greetings (their own times,
    days and texts kept; an automatic scene run of Good morning / Good night
    becomes a scene time `<id>.scene`), synced like any rule change.
- The stand-in Home Assistant can now act like the owner's Apple TV
  (`silentApps`, `--silent-apps` for the emulator): apps that are not
  reported, the screen it shows (`tvFront`), the screen saver after Back on
  the Home screen.
- Found on the emulator (a fault of the test script, no app change):
  greetings are no longer "upcoming" messages, so "Today" can be without
  its reminder line. Android's accessibility tree then merges the weather
  row's tap into the card's node, and the script tapped that node's centre,
  which is the Movie time scene button. The script now taps the row itself
  and selects the Home tab by its exact name ("Home settings" also starts
  with "Home"). A finger tap on the row was never affected; for a screen
  reader the card is then one item that opens Weather (a
  `Semantics(container: true)` around the row would keep it apart; not
  changed in 1.5.1).

## 7e. Version 1.6.0 (2 December 2026)

The owner's list of 1-2 December (15 items), built in five parts and
committed one by one (A: fixes 1-6, 11, 12; B: layout 7, 8; C: users 9, 10;
D: music 13; E: HomeOps Web 14; ideas for 15 in the report).

- **Apple Health check (1).** 1.5.1 decided from the embedded provisioning
  profile; Sideloadly with a free Apple ID can install a copy whose
  signature lacks `com.apple.developer.healthkit`. `SigningCheck` reads the
  executable's own code-signature entitlements (the XML plist in the
  signature blob) and the profile, in Dart; the signature decides. Connect
  is no longer blocked: HealthKit answers for itself.
- **Apple TV recording (2).** `openTvSettingsTop`: wake if asleep, open
  Settings, Up x12; no Back presses and no second launch (those closed
  Settings and started the screen saver on the owner's TV).
- **Medicine day (3).** `MedicationRepository.doseDay` (the day starts at
  2:00 AM), `dosesShownAt` / `nextDoseChange` (shown from 06:00 / 19:00,
  synced `medicine.showFrom.*`), a logged dose stays 4 s; the companion's
  "today" is the medicine day, the night reminder stays until 2:00 AM.
- **Night clock (4)** on the root navigator; **Tasks (5)** on the Calendar
  page; **tab bar softening (6)**: the shader gets the icon circles, label
  widths and the selected tab (`uShape`, `uIconText`, `uTextW0/1`,
  `uSkip`); **sidebar (11)** without the colour blobs; **colour modes
  (12)**: `Phosphor.filterFor(brightness)`.
- **Layout (7, 8).** One synced shared setting `layout` (`LayoutPrefs`):
  sections are never dropped (unplaced ones go to the end), 2-5 tabs, page
  part order and hidden parts.
- **Users (9, 10).** `Perm` catalogue, `AppUser`, `AdminLogin`
  (PBKDF2-SHA256, 60,000 rounds, 16-byte salt, constant-time check), the
  list and the sign-in synced, the user of a device local. Nobody chosen =
  "Who is using HomeOps?", never the admin. The shell resets on a user
  change and never builds a section the user may not see. Found while
  closing gaps: the pages scenes open (Good morning, Status, night clock)
  showed Google, medicine and reminder data to anyone; now they follow the
  user too, with a guest-vs-admin test.
- **Music (13).** Subsonic API (Navidrome) with token sign-in
  (`t = md5(password + salt)`, one salt per client so cover links stay
  cacheable); audioplayers 6.8.1 (MIT) behind an `AudioOut` interface;
  speakers through Home Assistant (`media_player.play_media` type music;
  the Apple TV gets the song from Home Assistant over AirPlay) and the Echo
  by Bluetooth (`select_source` with this device's name; an Echo cannot
  play a link). Android: `usesCleartextTraffic` (home servers are plain
  http) and `WAKE_LOCK`, a foreground notification while music plays;
  iPhone: `UIBackgroundModes audio`, `NSAllowsArbitraryLoadsForMedia`.
  Bugs found by the tests: a second remote watch listener survived
  `_stopRemoteWatch` and took the speaker's stop for the end of a song
  (now one watch only); a song that was starting when the service closed
  set a disposed notifier (closed guards).
- **HomeOps Web (14).** Decided with the security rules: no listener open
  to the network and no sign-in of our own. The Windows app listens on
  127.0.0.1 only; Tailscale Serve (run by the owner) gives tailnet-only
  https and adds `Tailscale-User-Login` (it strips that header from
  callers and does not add it for Funnel or tagged devices); the admin maps
  logins to HomeOps users. Host check against DNS rebinding, same-origin
  checks for changes, strict CSP, songs and covers proxied so the browser
  never sees the music server's sign-in. Phones cannot serve it (no
  Tailscale Serve there). Bug found by its UI test: a lazily created
  controller was first read in `dispose` on phones.
- **Toolchain.** "The input line is too long" came from PATH growing in
  the long-lived tool shell (the toolchain folders 20 times): `run.bat` and
  `analyze.bat` use `setlocal`; `env.bat` adds them only when its own
  `flutter.bat` is not found on PATH.
- Emulator: S16 (medicines by time, history in More) and S17 (one Settings
  launch, one Up x12, no Back) updated for 1.6.0; new S18 (account menu,
  night clock above the tab bar, Tasks, layout, music with a stand-in
  Navidrome that serves a real WAV tone, users with a guest).
- **Found by the first emulator run.** The bar for a new message ("Have
  you taken your morning tablets? · Open") never went away: in this
  Flutter version a bar with a button stays until it is closed
  (`SnackBar.persist` is true when there is an action), so it covered the
  bottom of the screen, and the Apple TV's Remote button under it, for
  good. It now closes after 5 s (10 s when important), and so does the
  Files "downloaded" bar (6 s, like the Undo bar). On phones, More ->
  Medicines from Overview opened the history below the More page, so
  nothing seemed to happen; a page opened from the More page now closes
  it. Both have widget tests.
- **Windows build.** audioplayers_windows brings the header-only Windows
  Implementation Library (WIL) through a Visual Studio `.targets` file,
  which the Ninja build cannot read (it even reached the linker):
  `fatal error C1083: Cannot open include file: 'wil/cppwinrt.h'`.
  `windows/CMakeLists.txt` adds the WIL include folder to the plugin and
  takes the `.targets` entry out of its link list.
- **Lab test clean-up and cancelled downloads.** In the second chain
  (temporary files moved to D: because C: was nearly full) the SFTP
  group's tear-down could not delete its temporary folder:
  `PathAccessException ... being used by another process` right after the
  folder download test wrote a `.tar.gz` there. The app had closed the file
  (the test had read it back); another program still held it. The
  tear-down now closes the services first and tries again for up to 5 s.
  In the next run the same thing hit the app itself: a cancelled download
  could not delete its `.part` file at once, and the failed deletion turned
  "cancelled" into "failed". The `.part` clean-up now tries again for up
  to 3 s and never changes the outcome (a warning in the log if the file
  stays).
- **Full music player on the Android emulator.** Impeller on OpenGL ES:
  the player's background was not drawn and the album page showed
  through. That GPU cannot link Impeller's gradient shader ("Fragment
  shader active uniforms exceed GL_MAX_FRAGMENT_UNIFORM_VECTORS (261)",
  then "Attempted to add an invalid command to the render pass"), and the
  blur layer stood over a cover that had not loaded. The player now has a
  plain black fill, the blur only over a cover that has loaded, and a plain
  darkening instead of a gradient; checked again on the emulator (S19).
  Its "Close the player" label also covered the whole player for a screen
  reader; it is its own small button now. Widget test for both.

## 7f. Version 1.7.0 (5-6 December 2026)

The owner's list of 5 December (8 items), committed in two parts (items
1-6, then the website, item 7); item 8 answered in the report.

- **Apple TV way (1).** The cause of "the new way is not saved, the old one
  stays": `saveTvBluetoothPath` refused ways over 30 steps without a
  message. Now `maxPathSteps` = 80 and a refusal says why; the recorder
  keeps `home` and `top_menu`; playback waits `tvAfterKeyWait` (1 s) after
  select, menu, home and top_menu; **Reset** saves an empty way, which
  syncs.
- **Music (2-4).** One song at a time was the cause of the stops (the next
  song needed HomeOps' Dart code, which the OS pauses). Android, iPhone and
  the browser now use just_audio 0.10.6 + audio_service 0.18.19 +
  audio_session 0.2.4: the whole queue sits in the system player (ExoPlayer,
  AVQueuePlayer), which goes on by itself and drives the lock screen, the
  notification, Control Center and headset buttons. `AudioOut.advanced`
  reports songs the player went on to; queue edits run one after another
  with a 700 ms quiet window, so index changes from edits are not taken as
  song changes; shuffle is a `reorder` around the playing song. Windows
  keeps audioplayers with the queue in Dart. The speaker button is the
  system's picker over the channel `homeops/route`: Android 14+
  MediaRouter2 `showSystemOutputSwitcher`, 12-13 the System UI media output
  dialog, 11 the Settings media output panel, else the Bluetooth settings;
  iPhone an `AVRoutePickerView` whose button is pressed from code; Windows
  `ms-settings:sound`. The Home Assistant speakers and the Echo by
  Bluetooth are removed. Rejected: our own Kotlin/Swift media session.
- **App icons (5).** `tool/make_icon_set.py`: ten icons with the same mark.
  Android: one `activity-alias` per icon; the new one is switched on before
  the old ones are switched off (DONT_KILL_APP). iPhone: alternate icon
  sets with `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`.
- **Looks (6).** `lib/ui/looks.dart`: nine looks with a dark and a light
  palette; Neon is the old theme value by value (a test compares every
  colour); text contrast at least 7:1 (grey text 4.5:1, buttons 3:1) in
  every look; the optional glow behind the pages.
- **HomeOps Web (7).** The owner: the website is "this exact app 1-1",
  with a sign-in, the core on C1. So the app is built with `flutter build
  web` and served by a small Dart core (`lib/web_core`, compiled for Linux
  with `dart compile exe --target-os linux`). Browser gaps closed in the
  app: SQLite as wasm in memory (`db_open_web.dart`, `web/sqlite3.wasm`),
  gzip without dart:io, no isolates, SSH over the core's WebSocket relay
  (`RelaySocket` as dartssh2's socket), Home Assistant's WebSocket and
  Navidrome's http through the core's proxy, Google access tokens from the
  core, downloads handed to the browser, VLC / UDP / mDNS / Process left
  out. The core: static files (ETag, 304, gzip), sign-in against the
  admin's PBKDF2 hash (fail-closed without settings), 256-bit session
  cookies (HttpOnly, Secure, SameSite=Strict), Origin checks for API calls
  and WebSockets, a growing pause after five wrong passwords, the relay
  and the proxy only to the addresses the app sent, 127.0.0.1 only;
  Tailscale Serve shares it in the tailnet. The app's Connect writes the
  settings file over its own SSH connection (umask 077, mode 600, JSON on
  stdin). Rejected: a LAN or 0.0.0.0 bind, Tailscale Funnel, and the 1.6.0
  page served by the Windows app (removed).
- **Found by testing (7).** With `Referrer-Policy: no-referrer` Edge sent
  the sign-in form with `Origin: null`, which the sign-in refuses: the
  core now sends `same-origin` (a test keeps refusing `Origin: null`).
- **Found on the emulator (looks).** Picking a look with a light from Neon,
  or switching the light, made the Settings page jump back to its top:
  `PageScaffold` gave the Scaffold a different body (a `Stack` with the
  light, a `SafeArea` without), so the page's scroll state was rebuilt. The
  body is now always the same `Stack`; `LookGlowBackground` paints nothing
  without the light. A widget test fails on the old code (323 -> 0).
- **Found by the release run (medicine row test).** At 00:12 the start
  page's widget test expected the calendar day, but the medicine day still
  was the day before (it starts at 2:00 AM) and no dose was shown before
  06:00. The test now uses the app's medicine day and show times of 02:00,
  so it passes at every hour.
- **Found by the release run (calendar).** The run started at 23:00 and the
  Calendar widget test failed: a new event on today's page starts "the
  next full hour", which after 23:00 is midnight of the next day. It now
  starts at 23:00 on the chosen day (`newEventStart`), with a test that
  uses fixed times instead of the clock.
- **Found on the emulator (music buttons).** In the second release run
  Android 11 showed the music notification with the song but no buttons.
  audio_service finds its button pictures with `getIdentifier()` from
  names that only the Dart code holds, so the release build's resource
  shrinker removed all seven `audio_service_*` drawables (`aapt2 dump
  resources` listed none), and Android's media controls skip an action
  without an icon. `android/app/src/main/res/raw/keep.xml` now keeps
  `@drawable/audio_service_*`; `test/services/android_release_resources_test.dart`
  checks that every drawable named from Dart is kept (it fails on the old
  file). On the emulator the notification panel, Quick Settings (with the
  progress bar) and the lock screen then showed the buttons, and Pause,
  Next and Play worked from there (`emu_s22_media_buttons.ps1`,
  `emu_s22b_lock_screen.ps1`; the emulator image has its lock screen
  switched off, so S22b switches the swipe lock on).
- **Found in the packages (old web page).** Flutter's build folders kept
  the files of the removed 1.6 web page asset, so the first release run's
  APK and zip still held `assets/web/`. The six old folders were deleted
  and the packages built again; the release run checks the zip for it.
- **Apple Health (8).** Apple lists HealthKit only for the paid developer
  programmes; the owner's iPhone confirmed the signature lacks it. The
  message now says so; a Shortcuts automation is offered as a free way.

## 7g. Version 1.8.0 (12-13 December 2026)

The owner's list of 6 December (9 items), plan approved on 12 December with
two rules of his own: the sleep timer lets the playing song finish, and
CarPlay is skipped for now. Defaults taken where he did not choose: iPhone
alerts come from HomeOps itself; the iPhone keeps Sideloadly (the app shows
and downloads the new version, it cannot install it).

- **Terminal (9).** `TerminalTextInput` and the terminal page: our own
  copy / paste / select-all intents (toolbar, Ctrl+Shift+C/V/A, Ctrl+V);
  Ctrl+C copies when text is selected, otherwise it is the interrupt; a
  visible cursor; pasted `\r\n` and `\n` become `\r` (what Enter sends),
  more than one line asks first; copied text loses padding spaces. xterm
  4.0.0 never calls `TerminalView.onTapUp`, so taps are found from the
  pointer events: a finger on the command line moves the shell's cursor
  with arrow keys (`cursorMoveForTap`, not in full-screen programs), and a
  tap brings the soft keyboard back. Touch and hold or a double tap opens
  Copy / Select all / Paste. The iPhone's space-bar trackpad sends arrow
  keys.
- **Found on the emulator (double tap).** A quick double tap (second tap
  shorter than the 100 ms press timeout) selected the word but showed no
  menu: xterm's tap recognizer reports the second tap when the finger
  lifts, during the gesture arena's sweep, after this page's `Listener` had
  already handled the pointer-up as "nothing selected". The pointer-up now
  decides in a microtask, after the terminal's own gestures; a widget test
  fails on the old code.
- **Testing touch on Android 11.** `adb shell input` creates events with no
  tool type, which Flutter reports as `PointerDeviceKind.unknown`; xterm's
  long-press recognizer accepts touch only, so touch and hold cannot be
  tried that way. Real finger events are written to the emulator's touch
  screen (`/dev/input/event2`, virtio multi-touch, 0..32767) with
  `sendevent` after `adb root` (the shell user may not write there). One
  `sendevent` process takes about 66 ms, too slow for the 300 ms double-tap
  window, so each tap of a double tap is one prepared buffer of
  `input_event`s written in one go (`emu_touch.ps1`).
- **Sleep timer (5).** 15, 30, 45 minutes, 1 hour, 1 hour 30 minutes or the
  end of this song. When the time is up the playing song finishes (the
  player stops 250 ms before its end); no fade, as the owner's rule asks.
- **Home Assistant devices offline (7).** A default rule ("A home device is
  offline", after 5 minutes; defaults version 3 adds it on devices that
  have the older defaults), checked by the companion like the server rule.
- **Notifications (4).** Android: new channels `reminders_sound` and
  `messages_sound` with the phone's notification sound (the old silent
  channels are deleted; a channel's sound cannot be changed after it is
  made), a test button and a link to the phone's settings for HomeOps.
  iPhone: local notifications, and a background task
  (`homeops.companion.check`, BGTaskScheduler, at the earliest every 20
  minutes; iOS decides when) that runs the same checks; Android checks
  every 15 minutes. Which phone was silent is still to be answered.
- **Settings search (2).** An index of every setting (`settingsIndex`,
  title, words, tab, anchor or page); a result switches the tab and scrolls
  only that tab's page to the setting with
  `RenderAbstractViewport.getOffsetToReveal`, then outlines it. Rejected:
  `Scrollable.ensureVisible`, which also nudged the tabs' `PageView`
  sideways.
- **Forgot password (3).** "Forgot password?" asks for the sync
  passphrase, checked against the description file on Google Drive
  (`SyncMeta.unlock`; a passphrase changed on another device counts), or
  offline against a copy kept on the device in secure storage (`sync.meta`,
  never synced); only then the new admin password is set. Without the sync
  the app explains what can be done; the website shows a hint only.
  Rejected: recovery codes, an e-mail reset (no server of ours), a reset
  without proof.
- **Music downloads (6).** In the app's data folder (`<data>/music`, file
  names are the md5 of the song id, `index.json`), so the phone counts them
  as data, not app size; Original (Subsonic `download`) or Smaller
  (`stream`, mp3, 192 kbit/s). iPhone: the folder is left out of backups
  over the channel `homeops/files` (`isExcludedFromBackup`); Android already
  keeps all app data out of backups. Signing out of the music server
  removes the downloads of that device; the clean-up only touches a folder
  whose index says it is HomeOps'. Rejected: just_audio's cache sources
  (the system may clear a cache) and public storage (other apps could read
  the files).
- **Updates (1).** `UpdateService`: GitHub `releases/latest`; files only
  from https://github.com; a file is kept only when its SHA-256 is in the
  release's `SHA256SUMS.txt` and that list carries an Ed25519 signature of
  the HomeOps release key (`ReleaseKeys`, pinenacl); otherwise it is
  deleted. Android: FileProvider and the system installer (the user
  confirms; Android refuses an APK signed differently). Windows: a hidden
  PowerShell waits for HomeOps' process to end, then runs the Setup with
  `/SILENT /SUPPRESSMSGBOXES /NORESTART /update=1`, and the Setup opens
  HomeOps again. iPhone: the release page. Tests never reach GitHub
  (`AppServices.forTesting` answers 503). `make_release.ps1` signs the list
  and fails without the key. Rejected: checksums without a signature
  (whoever could change a release file could change the list too) and an
  Android install without the system installer's confirmation.
- **HomeOps Web update (1).** From the app over SSH: the core and the site
  of the same signed release; on the server the new core starts with an
  empty site, an anonymous visit must get the gate's own refusal (401 with
  `WWW-Authenticate: Session realm="HomeOps Web"`, `/` a redirect to
  `/login`, `/login` 200), only then the site goes in and the visit is
  repeated; otherwise `docker stop homeops-web`, and the app says STOP. A
  lab test runs the script with the real core and with a core that lets
  everyone in (stopped before the site goes in).
- **Found by the release run (Windows).** Three download tests failed with
  errno 32 ("file in use") when the temporary folder was on the other
  drive: deleting or renaming a just-written file can meet a scanner's
  lock. Deletes and renames now try again for up to 3 seconds (music
  downloads and updates).
- **Found before publishing (build paths).** A scan of every file inside
  the release files for the private values of the commit check found the
  Windows user name in the Android and Windows Dart code (the file URI of
  `.dart_tool/flutter_build/dart_plugin_registrant.dart`) and in two
  Windows plugin DLLs (`__FILE__` of their sources through
  `.plugin_symlinks`, of the C++/WinRT headers and of the WIL NuGet
  package in the build folder). 1.7.0 and earlier have the same. A first
  try through `subst B:` failed: Gradle (and Flutter's Windows step)
  resolve the drive back to the real path, so the APK kept the name and
  the Windows build missed `flutter_windows.dll.lib`; a copy on the USB
  drive D: failed too (Windows does not start programs from it: Gradle's
  `gradlew.bat`, the plugin's `nuget.exe`). The release's Windows and
  Android packages are now built from a copy of the project in `C:\hb`
  (access for this account only, removed after the build), with
  `CL=/DWINRT_NO_SOURCE_LOCATION` for C++/WinRT's header paths and
  `nuget.exe` from the toolchain, and the scan runs before every release. The Google sign-in client
  (id and secret of the installed-app client for the Drive sync) is
  compiled into the apps on purpose, as since 1.5.

## 8. Builds

- Windows: release build with the portable toolchain, packaged as a per-user
  Inno Setup installer and a portable zip.
- Android: see the release notes for the APK build and signing details.
- iOS (since 1.4.0): unsigned IPA built by GitHub Actions on a Mac
  ([docs/BUILDING.md](docs/BUILDING.md)); signed and installed by the owner
  with Sideloadly and a free Apple ID.
