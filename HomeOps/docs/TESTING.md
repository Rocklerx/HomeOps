# Testing

## Latest result

Run on the night of 12 to 13 December 2026 on the development PC (Windows
11, Flutter 3.50.1), `flutter test --concurrency=1`, version 1.8.0 (commit
da4f5ff), in the release run:

**490 tests: 482 passed, 0 failed, 8 skipped.** The unit, widget and
HomeOps Web core tests (431 passed, 8 skipped, 00:27-00:30, with the lab
running for the tests that need it) and the lab tests (51 passed,
00:30-00:32) ran separately; the eight skipped ones are the Liquid Glass
pixel tests, and with `flutter test --enable-impeller
test/ui/glass_refraction_test.dart` all eight passed. The logs are in
[`test-reports/2026-12-12-unit-widget-tests-1.8.0.log`](test-reports/2026-12-12-unit-widget-tests-1.8.0.log),
[`test-reports/2026-12-12-lab-tests-1.8.0.log`](test-reports/2026-12-12-lab-tests-1.8.0.log)
and
[`test-reports/2026-12-12-impeller-glass-1.8.0.log`](test-reports/2026-12-12-impeller-glass-1.8.0.log)
(on the development PC; test reports are not in the public repository).

New in 1.8.0 (the owner's list of 6 December):

| Suite | File | Tests | Needs the lab |
|---|---|---|---|
| Terminal: Select all takes the whole history and Ctrl+C copies it (no interrupt), then is the interrupt again; the toolbar's Select all, Copy and Paste, and Paste (also Ctrl+V) asks before many lines; right-click with Copy only for a selection; a finger on the command line moves the cursor with arrow keys, a mouse click does not; a tap brings the soft keyboard back; the iPhone's space-bar trackpad moves one character per cell; touch and hold, and a quick double tap (found on the emulator), offer Copy, Select all and Paste; copied text without padding | `test/ui/terminal_input_test.dart` | 9 new | no |
| Sleep timer: at the end of the time the song plays to its end, then the music stops (Play starts the next one); "after this song" also when the player went on by itself; the time running out while paused; a seek moves the stop. A long pause lets the system player go (Android keeps the phone awake while it is held), Play goes on where it was | `test/services/music_test.dart` | 4 new | no |
| Home Assistant device offline: after 5 minutes one message per device, the same on every device, resolved when it is back; the rule is added for someone with the 1.6 / 1.7 defaults, his own rules unchanged; the background check (Android, iPhone) reads Home Assistant's devices | `test/services/companion_test.dart` | 3 new | no |
| Settings search: every word must start a word of the setting, title words count most; pages outside Settings and what the user may not open; every entry leads to a tab and a part, or a page; type, tap a result, its tab opens with the part at the top | `test/ui/settings_search_test.dart` | 4 | no |
| Forgot password: the passphrase checked with Google Drive (a stand-in) and offline with the copy kept on the device; one changed on another device counts; a new admin password only after the passphrase; without sync nothing to check. On screen: the dialog on the admin sign-in, and the explanation without sync | `test/services/admin_reset_test.dart`, `test/ui/users_ui_test.dart` | 4 + 2 new | no |
| Music downloads (stand-in Navidrome): a song saved in HomeOps' data folder plays from the file; the smaller copy is an MP3 the server makes; a refused download leaves nothing behind; downloads come back after a restart, half-saved and unknown files are removed; signing out removes them. On screen: an album with one tap, the Downloaded page plays from the files, Remove all | `test/services/music_downloads_test.dart`, `test/ui/music_ui_test.dart` | 5 + 1 new | no |
| Updates: versions compare by their numbers; the checksum list as `sha256sum` writes it; a signature counts only for the same bytes and the trusted key; a newer release is found, downloaded with progress, checked against the signed list and kept for the installer; up to date, GitHub asking to wait, no network; a file that is not the signed one is removed; a list not signed with the key is refused before any download; files from anywhere but https://github.com are not used; the check of the day; clean-up at the start; the Windows Setup runs silently after HomeOps has closed and opens it again; HomeOps Web: the gate's own refusal before and after the new site | `test/services/update_test.dart` | 12 | no |
| HomeOps Web update script in the lab, with the real core: the gate refuses anonymous visitors with an empty site, then the new site goes in; with a core that lets everyone in: stopped before the new site goes in | `test/integration/web_update_lab_test.dart` | 2 | yes |

What the 1.8.0 runs found (all fixed before the release build):

- three music download tests failed in the first release run with "file
  in use" (errno 32) when the temporary folder was on the other drive:
  Windows (a virus scanner) can hold a just-written file for a moment.
  Deletes and renames of downloads and updates now try again for up to 3
  seconds;
- on the emulator with real finger touches (below): a quick double tap
  selected the word but showed no menu. The terminal's tap recognizer
  reports such a tap only when the finger lifts, after the page had
  already decided; the page now decides after the terminal's own gestures.
  The new widget test fails on the old code;
- reading the website update against the security rules before the
  release: it put the new core and the new site in together and only then
  asked the website as an anonymous visitor, and it accepted any 401 and
  left the website running when the check failed. It now starts the new
  core with an empty site, needs the sign-in gate's own refusal (401 with
  `WWW-Authenticate: Session realm="HomeOps Web"`) before the site goes
  in, and stops the website when an answer is not the gate's (lab test);
- a scan of the release files' contents (every file inside the APK, the
  IPAs, the portable zip and the website tarball, and the website core)
  for the private values the commit check looks for: the Windows user name
  was inside the Android and Windows Dart code and two Windows plugin
  DLLs, as part of build paths the compilers keep (also in 1.7.0 and
  earlier). The release packages are now built from a copy of the project
  outside the user folder, and the scan runs before publishing. The Google sign-in
  client of the Drive sync is in the apps by design (an installed-app
  client, since 1.5).

Earlier, 1.7.0 (6 December, commit ba98159 with two test clean-ups and the
`keep.xml` fix):

**444 tests: 436 passed, 0 failed, 8 skipped.** The unit, widget and
HomeOps Web core tests (387 passed, 8 skipped, 03:03-03:06, with the lab
running for the one browser-path test that needs it) and the lab tests
(49 passed, in the release run at 00:42-00:44) ran separately. The eight
skipped ones are the Liquid Glass pixel tests, which need the Impeller
renderer; run with `flutter test --enable-impeller
test/ui/glass_refraction_test.dart` all eight passed. In the release run
itself one HomeOps Web core test failed only in its clean-up (Windows held
a file of its temporary folder for a moment: "being used by another
process"); its clean-up now tries again for a few seconds, like the lab
tests', and the run above passed. The logs are in
[`test-reports/2026-12-06-unit-widget-tests-1.7.0.log`](test-reports/2026-12-06-unit-widget-tests-1.7.0.log),
[`test-reports/2026-12-06-lab-tests-1.7.0.log`](test-reports/2026-12-06-lab-tests-1.7.0.log)
and
[`test-reports/2026-12-06-impeller-glass-1.7.0.log`](test-reports/2026-12-06-impeller-glass-1.7.0.log)
(on the development PC; test reports are not in the public repository).
Before: 1.6.0: 415 of 423 with 8 skipped, 1.5.1: 351 of 358 with 7 skipped, 1.5.0: 343 of 350 with 7
skipped, 1.4.0: 311 of 316 with 5 skipped, 1.3.1: 295 of 297 with 2
skipped, 1.3.0: 290 of 291 with 1 skipped, 1.2.1: 211 of 211, 1.2.0: 205
of 205, 1.1.0: 173 of 173, 1.0.1: 137 of 137, 1.0.0: 125 of 125 passed.

New in 1.7.0 (the owner's list of 5 December):

| Suite | File | Tests | Needs the lab |
|---|---|---|---|
| Apple TV way: Home is kept; ways up to 80 steps are saved, longer ones refused with the reason (the old way no longer stays silently); Reset deletes the way (synced) | `test/services/home_test.dart` | 1 new | no |
| Apple TV way playback against the stand-in: the way goes in pieces that end at every OK, Home and Back (Menu), with a pause after each such piece (1 s in the app); the arrows in between go together | `test/services/home_test.dart` | 1 new | no |
| Music in the system player, with a stand-in player: the whole queue goes to the player, which goes on by itself, and a song that ends counts as played; the lock screen and notification buttons do what HomeOps' own buttons do; a pause from outside HomeOps (a call, a headset) shows in the player; the speaker button opens the system's own choice of speakers | `test/services/music_test.dart` | 4 new, 3 removed (the Home Assistant speakers and the Echo by Bluetooth) | no |
| Looks and app icons: every look readable in dark and in light (text 7:1, grey text 4.5:1, buttons 3:1); Neon is the 1.0-1.6 theme value by value; a look changes the whole app and its light behind the pages can be switched off; picking a look or switching its light keeps the page where it was (found on the emulator); ten app icons, picking one asks the system and marks it; no icon change on Windows and in a browser | `test/ui/looks_icons_test.dart` | 6 | no |
| HomeOps Web core: 127.0.0.1 by default; anonymous visitors get only the sign-in page (401 with the gate's `WWW-Authenticate` for everything else, `Referrer-Policy: same-origin`); the admin's sign-in against the app's PBKDF2 hash, another site's or a hidden (`null`) Origin refused, wrong passwords slowed down; the cookie HttpOnly, Secure, SameSite=Strict, Sign out ends it; no settings or a new admin password: no sign-in, old sessions end; the session's sync key, Google tokens without the refresh token; the SSH relay only to the servers the app sent; the proxy only to the origins the app sent, song ranges exact; no way out of the site folder, 304 and gzip; settings checked; the same PBKDF2 as the app | `test/web_core/core_server_test.dart` | 11 | no |
| HomeOps Web, the browser's own code paths through the real core with the session cookie: the session; Home Assistant's WebSocket client; a Home Assistant address the app did not send is refused with the core's reason; the Subsonic client over the proxy; an SSH address the app did not send is refused; the app's connection manager reaches the lab through the relay | `test/web_core/web_path_test.dart` | 6 | the last one |
| A new calendar event after 23:00 stays on its day | `test/ui/calendar_ui_test.dart` | 1 new | no |
| The Android release build keeps every notification icon that the Dart code names (the music notification's buttons, found on the emulator) | `test/services/android_release_resources_test.dart` | 1 | no |
| Removed with the 1.6 HomeOps Web: `test/services/web_access_test.dart` (5), `test/ui/web_access_panel_test.dart` (2) | | -7 | |

What the 1.7.0 runs found (all fixed before the release build):

- in the local browser check (headless Edge against the core with stand-in
  settings): the core's `Referrer-Policy: no-referrer` made Edge send the
  sign-in form with `Origin: null`, which the sign-in rightly refuses, so
  nobody could sign in from a real browser. The core now sends
  `same-origin`; a test checks it and that `Origin: null` is still refused;
- the release run started at 23:00 and the Calendar widget test failed: a
  new event on today's page starts "the next full hour", which after 23:00
  is midnight, the next day. It now starts at 23:00 on the chosen day; a
  test with fixed times covers it;
- on the emulator (S21): picking a look with a soft light (from Neon) or
  switching the light made the Settings page jump back to its top. The
  page's body had another shape with the light, so it was built anew; it
  is now always the same. The new widget test fails on the old code
  (scrolled to 323, then 0);
- on the emulator (S20 run 2): Android 11 showed the music notification
  with the song but **without its buttons**. The release build's resource
  shrinker had removed audio_service's button pictures (the plugin looks
  them up by name, which the shrinker cannot see), and Android leaves out
  a notification button that has no picture (the APK's resource table had
  none of the 7 `audio_service_*` pictures). `android/app/src/main/res/raw/keep.xml`
  now keeps them; the new test fails with the old `keep.xml`
  ("@drawable/audio_service_skip_previous is only named from Dart") and
  passes with the new one; both APKs now hold the 7 pictures, and S22 and
  S22b below show the buttons working in the notification panel, in Quick
  Settings and on the lock screen;
- the release packages of run 1 still held the 1.6 HomeOps Web page
  (`flutter_assets/assets/web/`): Flutter's build folders keep the files of
  an asset that was removed. The six old folders were deleted and the
  packages built again; the APK and the portable zip of the release have
  no `assets/web/` and all ten app icon pictures;
- test faults: the new browser-path SSH test needed the interactive
  host-key approval that the lab tests use; the start-page test expected
  the calendar day where the app (rightly) uses the medicine day, which
  starts at 2:00 AM, and no dose shows before 06:00, so it failed when run
  at 00:12 (it now uses the medicine day and show times of 02:00); a HomeOps
  Web core test's clean-up met a file Windows still held (it now tries
  again).

New in 1.6.0 (the owner's list of 1-2 December):

| Suite | File | Tests | Needs the lab |
|---|---|---|---|
| Apple Health check from the installed copy: the executable's own signature with and without Apple Health (an unsigned build has none); the embedded profile with and without it, also inside bytes that are not UTF-8; Apple Health set to false, or only named outside the entitlements, is not a permission; the signature decides, the profile is the fallback; the words for the panel | `test/services/signing_check_test.dart` | 7 | no |
| Apple Health: a signature with the permission is "yes" whatever the profile said; without it, Connect still asks Apple Health and shows its answer | `test/services/health_test.dart` | 2 new, 1 replaced | no |
| Apple TV remote against the stand-in Home Assistant: before recording only Settings and Up x12 (no Back, no second launch); the Bluetooth button wakes it, opens Settings, moves to the top, then exactly the recorded way | `test/services/home_test.dart` | 2 new, 2 replaced | no |
| Medicine day: it starts at 2:00 AM; a dose logged after midnight counts for the evening before; doses shown from 06:00 and 19:00 (his own show times, synced); a logged dose stays 4 s; the next change of the row; the night reminder stays open after midnight and ends at 2:00 AM | `test/data/medicine_day_test.dart` | 9 | no |
| Layout: his order, with sections he never placed added at the end and none twice; 2 to 5 tabs; page parts in his order, new parts after, hidden parts left out; saved and read back (synced), broken text is the standard order | `test/data/layout_prefs_test.dart` | 5 | no |
| Settings -> Layout: the arrows change the order and it is saved; opening the tasks shows them first on the Calendar page, in groups | `test/ui/tasks_layout_ui_test.dart` | 2 | no |
| Users: without users HomeOps is the admin's, as before; the admin's sign-in (the password is never stored); switching to the guest takes the admin's access away until the password; log out asks "Who is using HomeOps?" with no permissions meanwhile; a removed user's device never falls back to the admin; users and pictures synced; users off again with the password | `test/services/users_test.dart` | 7 | no |
| Users on screen: the guest sees the start page, Home and Servers only, the admin all of it; log out, the guest with one tap, the admin with the password; Good morning and the night clock show a guest no Google, medicine or reminder data; the tab bar in the owner's order; the user menu | `test/ui/users_ui_test.dart` | 6 | no |
| Music against a stand-in Navidrome (`test/support/fake_subsonic.dart`, which checks the token): a token on every request, never the password; addresses as typed; the library (albums, songs, artists, playlists, search, favourites); plain messages for a wrong password, a broken server and a page that is not Navidrome; the password only in secure storage; an album with next, previous, repeat all and one; shuffle; Up Next; hearts; played reports; the queue after a restart; the speakers, a song on the Apple TV through the stand-in Home Assistant, and an Echo by Bluetooth | `test/services/music_test.dart` | 14 | no |
| Music on screen: sign in, an album, a song plays, the mini player and the full player; a guest without Music has no Music page and no mini player, and the music stops | `test/ui/music_ui_test.dart` | 2 | no |
| HomeOps Web: off by default, on it listens on 127.0.0.1 only; without Tailscale identity 401, an unknown login 403, nothing of HomeOps sent; the admin's login sees everything, changes only from the page itself; a guest's login only the guest's permissions; music through HomeOps (the browser never gets the music server's sign-in) | `test/services/web_access_test.dart` | 5 | no |
| HomeOps Web panel: on Windows the switch (off by default) and the port; on a phone how it works and who may use it | `test/ui/web_access_panel_test.dart` | 2 | no |
| Colour modes colour the text, not the backgrounds | `test/ui/neon_test.dart` | 1 | no |
| Glass pixels (Impeller): the softening hugs each icon and label and leaves out the selected tab | `test/ui/glass_refraction_test.dart` | 1 | no |
| Found on the emulator: the message bar closes by itself (5 s, 10 s when important); on a phone, More -> Medicines shows the history and closes the More page; the full player covers the page behind it (a black fill, no blur layer without a cover) and "Close the player" is its own small button | `test/ui/message_bar_test.dart`, `test/ui/app_widgets_test.dart`, `test/ui/music_ui_test.dart` | 2 + 1 + (updated) | no |

What the 1.6.0 runs found (all fixed before the release build):

- **the message bar at the bottom never closed**: in this Flutter version
  a bar with a button ("Open") stays until it is closed unless it says
  otherwise; it covered the bottom of the screen (on the emulator also the
  Apple TV's Remote button). It now closes after 5 s (10 s when
  important), and so does the Files "downloaded" bar;
- on a phone, **More -> Medicines** from Overview opened the history below
  the More page, so nothing seemed to happen; a page opened from the More
  page now closes it;
- the Windows build stopped at `wil/cppwinrt.h` (the music plugin brings
  its headers through a Visual Studio file that the Ninja build cannot
  read); `windows/CMakeLists.txt` adds them;
- by the tests while building: a second watch on a speaker survived and
  took the speaker's stop for the end of a song; a song that was starting
  when HomeOps closed set a closed notifier; on phones the HomeOps Web
  panel made its port field only when the panel closed, which Flutter
  does not allow;
- the lab tests on Windows: another program can hold a file that was just
  written for a moment ("being used by another process"). The tests'
  clean-up of their temporary folder now tries again for up to 5 s, and in
  the app a cancelled download whose `.part` file could not be deleted at
  once was reported as failed; its clean-up now tries again for up to 3 s
  and keeps the outcome "cancelled";
- on the Android emulator (Impeller on OpenGL ES) **the full music player
  showed the page behind it**: that GPU cannot run Impeller's gradient
  shader, and the blur layer stood over a cover that had not loaded. The
  player now has a plain black fill, the blur only over a loaded cover and
  a plain darkening; its "Close the player" label no longer covers the
  whole player for a screen reader.

New in 1.5.1 (the owner's findings with 1.5.0 on 1 December):

| Suite | File | Tests | Needs the lab |
|---|---|---|---|
| Apple TV app launches against the stand-in Home Assistant, which can now behave like the owner's Apple TV (`silentApps`: an app that only opened, and Settings, are not reported; the old app name stays): an app that is not reported is "sent" (blue), never "could not be opened"; an old app name ("Neptune" on the Home screen) no longer stops the request; an app the Apple TV does not have is not sent; one that reports is still "confirmed" | `test/services/home_test.dart` | 2 new, 1 changed | no |
| Bluetooth shortcut without any report of Settings: wake, Settings, Back x4 for a way 2 pages deep (2 pages, Settings closed, one on the Home screen), Settings again on its list, Up x12, the recorded way; the stand-in TV ends on the Bluetooth page with no screen saver; recording starts at the top wherever Settings was left (Back x6); the number of Back presses per way (3 to 8) | `test/services/home_test.dart` | 1 new, 1 changed | no |
| Apple Health: Connect asks for sleep and medications in two calls; a copy without the Health permission never calls Apple Health; a failing medications step still connects the sleep; HomeOps closed in the middle of a step: the next start names the step, leaves medications out (or switches the reading off) and does not do it again by itself; "Try medications again" | `test/services/health_test.dart` | 3 new, 1 changed | no |
| Greetings: the friendly messages are the greeting of "Today" for 3 hours or until the next one (also after midnight), with the day's summary; his own greeting with its own text; never a message or a planned notification, an old open one is resolved; from 1.5.0: Take a break goes, the four become greetings with his times and texts, an automatic Good night stays a scene time of its own, other rules unchanged; the defaults (12, no Take a break) | `test/services/companion_test.dart` | 2 new, 5 changed | no |
| The start page shows a greeting message in place of the clock's greeting, with its line below the date | `test/ui/neon_test.dart` | (updated) | no |
| The Apple TV card says "asleep" (not the old app) while it sleeps | `test/ui/home_ui_test.dart` | (updated) | no |

What the 1.5.0 runs found (all fixed before the release build):

- three expectations still on the 24-hour clock;
- the drive check gave up at a server's first connection instead of
  showing the host-key prompt (it now shows it, like every other first
  connection);
- **Safely unmount did not see programs that use the drive**: it called
  `fuser -m -- <mount point>`, and fuser (psmisc 23.7) takes no `--`: it
  stops reading names there, checks nothing and prints nothing. The
  unmount then went ahead and the system refused it ("target is busy"), so
  nothing was lost or forced, but the message was the system's instead of
  "programs still use the drive". Now `fuser -m <mount point>` (the mount
  point always starts with `/`, so it cannot be taken for an option); the
  unit test checks the call, and the lab test reaches the refusal;
- the Apple TV card could name the last app while the Apple TV was asleep
  (see the emulator section);
- four test problems: a message one hour old was "yesterday" just after
  midnight; a pixel test's backdrop had no height; in the lab, background
  programs started through `wsl.exe` were ended when `wsl.exe` returned, so
  the "drive in use" and "lock held" cases were not really held; the lab
  had no `fuser` or `lsof`, so the unmount itself was never reached. The
  drive lab test now keeps its lock holder and its "in use" program open
  while HomeOps runs, and the lab has `fuser` (package psmisc, added to the
  LAB only, on 1 December).

New in 1.5.0 (the owner's list of 30 November, evening):

| Suite | File | Tests | Needs the lab |
|---|---|---|---|
| Mount button against the lab: a small image file listed in the lab's own `/etc/fstab` (with `nofail`) stands in for the external drive. Check (not mounted, its fstab options); mount, then the check that the drive from fstab is what got mounted (with its size); a second mount says "Already mounted"; a program working in the drive's folder: unmount refused ("programs still use the drive", found by `fuser`), the drive stays mounted; once free: unmounted. A drive whose UUID is not plugged in: "not detected", nothing mounted; a mount point that is not in fstab is never mounted; while another run holds the lock: "Another mount or unmount is running", nothing mounted, and the next run mounts; "Why?" shows the mount unit and the kernel's disk messages. The lab's fstab is as before afterwards | `test/integration/drive_lab_test.dart` | 5 | yes |
| Mount button logic: only plain mount points below a top folder (never `/`, `/boot`, `/home` …); the scripts quote the mount point and never repair, format or force (no ntfsfix, fsck, mkfs, `-f`, `-l`); the states of a drive from the server's answer; mount errors in plain words (an NTFS drive "not closed properly": what to do instead, never "repair it"); containers that keep data on the drive | `test/services/drive_test.dart` | 5 | no |
| Apple TV remote against the stand-in Home Assistant: only known keys are sent, a key press says "Sent"; volume: the player's own step when it has one, else the remote's volume keys; Bluetooth shortcut: wakes the Apple TV, opens Settings, backs out to its top (Menu until the Apple TV reports that Settings closed), opens it again, then the recorded way; a recorded way with other keys is not used | `test/services/home_test.dart` | 4 | no |
| Apple TV on the Home page: now playing, the remote, recording the Bluetooth way | `test/ui/home_ui_test.dart` | 1 | no |
| Google Calendar changes (recorded-style answers of the Calendar API): which days an event is on; the request body (timed in UTC, all-day with the next day as end, switching between the two clears the other form); a change Google refuses is explained; a month is read once with the days around it and kept on the device; add, change and delete go to Google and the month is read again; an older read-only sign-in may read but not change | `test/services/calendar_test.dart` | 6 | no |
| Calendar page: dots on the days with events, the day's events and their details, add and edit; without Google Calendar the page says what to do; a draft from an event (timed and all-day) | `test/ui/calendar_ui_test.dart` | 3 | no |
| Messages page: Upcoming and History folded away, History with its two drop-downs and day headings; a swipe dismisses a message (skips an important one), with Undo; the drive of a "not connected" message (also from a 1.4 message) for its Mount button | `test/ui/messages_ui_test.dart` | 3 | no |
| Apple Health with a stand-in for the iPhone side (the app's Health channel): a night with stages (Apple Watch; overlaps counted once; the night is 6 PM to 2 PM), a night from the iPhone alone; Connect reads the nights and keeps them as a synced setting; taken doses of linked medicines go into the medicine log once, in the right slot; without the Health permission it says why | `test/services/health_test.dart` | 5 | no |
| Glass pixels (Impeller): the label blur is smooth (no faint copies of a sharp edge); the floating status line is softened behind its whole line of text and not outside it | `test/ui/glass_refraction_test.dart` | 2 | no |
| Updated: the 12-hour clock in messages, rules and the weather; the start page without recent activity, with the medicine row and the server meters; the tab order; the version | `test/services/companion_test.dart`, `test/services/weather_test.dart`, `test/ui/neon_test.dart`, `test/ui/app_widgets_test.dart`, `test/core/core_test.dart` | (updated) | no |

New in 1.4.0 (the owner's list of 30 November):

| Suite | File | Tests | Needs the lab |
|---|---|---|---|
| Glass pixels (Impeller): on a clear tab bar the page is blurred behind each tab's label, sharp between the tabs and outside the bar; without the label blur the bar stays fully clear; the darkening behind the labels is about 10 % | `test/ui/glass_refraction_test.dart` | 3 | no |
| Glass look: the label blur is 2 px on clear glass, half at a quarter of the slider, gone from the middle on, with Reduce transparency and without refraction; darker behind light labels, lighter behind dark ones | `test/ui/glass_test.dart` | 1 | no |
| Apple TV power against the stand-in Home Assistant: off and on confirmed by the reported state, the remote's suspend command when turn_off does not reach it, honest "did not report" when nothing answers, already asleep = nothing sent, unreachable reported; a scene step puts it to sleep | `test/services/home_test.dart` | 7 | no |
| Light colours: whites clamped to the bulb's range, colours only to colour bulbs, a white as a colour on colour-only bulbs, names and hex values, hue/saturation round trip, your own colours saved once (synced setting) and removed, a custom colour reaches the bulb | `test/services/home_test.dart` | 5 | no |
| Apple TV power button and the bulb sheet (whites, colours, My colours, the colour picker) on the Home page against the stand-in | `test/ui/home_ui_test.dart` | 1 | no |
| Scene times: sunset minus 15 minutes from the forecast, "run by itself" carried in the message, nothing without a weather place, no time moved to another day, Good night still only offers its scene; the scene editor's sentences ("15 min before sunset, weekdays") | `test/services/companion_test.dart`, `test/ui/home_ui_test.dart` | 2 | no |
| Start page: a servers summary instead of the meters, no "All clear" card; its "Meters" opens the Servers page with the meters, and the list is one tap away | `test/ui/neon_test.dart` | 1 (updated) | no |

New in 1.3.1 (the owner's feedback on 1.3.0):

| Suite | File | Tests | Needs the lab |
|---|---|---|---|
| Settings in five tabs (Display, Accounts, Servers, Security, About): all five fit across a phone, each tab shows only its own group | `test/ui/app_widgets_test.dart` | 1 | no |
| Tab bar: sliding along it opens the item where the finger is lifted (nothing opens while the finger is down); touch, hold, then slide (also drifting up or down) does the same; a slide back to its start acts like a tap | `test/ui/glass_test.dart` | 3 | no |
| "Reduce transparency" draws one opaque colour with no glass effect (dark and light); clear glass is not blurred | `test/ui/glass_test.dart` | 1 (+1 updated) | no |
| Glass pixels (Impeller): a bar near the bottom shows what is right behind it, not the top of the screen | `test/ui/glass_refraction_test.dart` | 1 | no |

New in 1.3.0:

| Suite | File | Tests | Needs the lab |
|---|---|---|---|
| Disk meters: bind mounts kept as aliases, USB drives get a meter once seen and say "Not connected" when unplugged, a configured list wins, labels | `test/services/disk_meters_test.dart` | 5 | no |
| Weather: Open-Meteo answer parsed, rain outlook from 15-minute and hourly steps, greeting, client against a stand-in, cache and refresh, places / disk meters / shared settings synced (incl. delete) | `test/services/weather_test.dart` | 7 | no |
| Companion rules with a clock that can be moved: schedules, medicine reminders only while not logged, breaks, tasks, events, rain once per spell, servers offline after 10 min (merged, none when nothing is reachable), backups, drives, quiet hours, snooze, notifications planned ahead with repeats | `test/services/companion_test.dart` | 11 | no |
| Liquid Glass look: tint from the slider, reduce transparency; refraction pixels (Impeller only) | `test/ui/glass_test.dart`, `test/ui/glass_refraction_test.dart` | 2 + 1 | no |
| Home Assistant against a stand-in on 127.0.0.1 (`test/support/fake_ha.dart`): addresses, login through the address that answers, Tailscale preferred, home Wi-Fi when Tailscale is down, wrong token refused, connection test, live states, reconnect after a restart | `test/services/home_test.dart` | 8 | no |
| Confirmed actions: success only after the device reported its new state, a device that does not answer is "not confirmed", nothing optimistic, unavailable devices, bulb brightness and warm colour, Apple TV woken + app opened and confirmed by the reported app / not confirmed, Echo pause, essential devices stay on | `test/services/home_test.dart` | 9 | no |
| Devices, groups, default scenes (once; a deleted one stays deleted), scene steps | `test/services/home_test.dart` | 4 | no |
| Scenes: essential devices skipped, ask-before-off devices make it ask, missing TV socket shown as not set up, Good night with every step confirmed + red night mode + night clock + Undo, end result names what did not complete, Undo only for 30 s, without Home Assistant; devices, scenes, addresses and the token reach a second device by sync | `test/services/home_test.dart` | 7 | no |
| Backup checks: systemd times (UTC, unix, local), status-file words, discovery (services with timers, status files; odd names and `..` paths refused), shell quoting, OK / Running / Failed / Overdue / timer stopped / old status file not a failure / status file FAILED / missing / unit removed, repository | `test/services/backup_test.dart` | 14 | no |
| Google Calendar and Tasks with recorded-style answers: events (timed, all-day, cancelled), tasks, plain-language API errors, read into the device cache with GET only, not more often than every 15 min, one failing API does not stop the other, nothing read without permission, "Stop using" forgets | `test/services/google_data_test.dart` | 8 | no |
| Database v4 (new tables and columns, upgrade from 1.0) | `test/data/migration_test.dart` | (updated) | no |
| Screen-reader names (found on the emulator): every device tile is one button "Socket 2, OFF" with a tap action, the bulb's brightness button stays separate, the bell says "Messages" / "1 message waiting"; the narrow sidebar names every section and marks the selected one (the whole sidebar was missing from the screen-reader tree before); the Home page on a 420-point phone has no overflow; a scene's page (night clock) opens when the run sheet closes but not after Undo (also found on the emulator) | `test/ui/home_ui_test.dart` | 3 | no |

New in 1.2.1:

| Suite | File | Tests | Needs the lab |
|---|---|---|---|
| Fonts: Inter on Android, Windows and Linux, the Apple system font (SF Pro) on iOS and macOS; page titles not in the metric font; Apple-like letter spacing; only metric panels use the wide metric font | `test/ui/glass_test.dart` | 3 | no |
| Liquid Glass tab bar: one button per section with its selected state, a tap selects; the page runs to the bottom edge under the bar and its padding clears the bar; on a phone the start page's status line floats in glass above the bar (on a desktop it does not) | `test/ui/glass_test.dart` | 3 | no |
| Shell tests updated for the glass tab bar | `test/ui/app_widgets_test.dart` | (2) | no |

New in 1.2.0:

| Suite | File | Tests | Needs the lab |
|---|---|---|---|
| Stream server for "Play in VLC": Range header parsing, MIME types, listener on 127.0.0.1 only with a random link, whole file / HEAD / ranges / suffix ranges, 416 / 404 / 405, a player that disconnects mid-file (read cancelled, next request fine), Stop and idle expiry close the listener, three parallel ranges | `test/services/media_stream_test.dart` | 9 | no |
| "Play in VLC" over SFTP: a 3 MB file on the lab read through the stream server, whole file (SHA-256), seeks, the last 64 KB, three parallel ranges | `test/integration/media_lab_test.dart` | 1 | yes |
| Sync encryption: Argon2id against the RFC 9106 test vector, seal/open, wrong key, changed byte, foreign data, passphrase unlock / wrong passphrase / new passphrase keeps the data key, time of the key derivation | `test/services/sync_test.dart` | 3 | no |
| Sync between two simulated devices: servers, passwords, host keys, web addresses and medicine log arrive; Google only sees ciphertext; newer edit wins; deletions travel and stay deleted; an undone dose disappears on the other device; the same server set up on both devices appears once with its history; data under another key is reported, not applied; forged secret names are refused | `test/services/sync_test.dart` | 6 | no |
| Google sign-in against a fake Google on 127.0.0.1: PKCE (the token endpoint checks S256 of the verifier), loopback redirect, wrong `state` refused, cancel, missing Drive permission explained, expired test-mode sign-in forgets the token | `test/services/google_test.dart` | 5 | no |
| Google Drive app folder against a fake Drive: multipart create in `appDataFolder`, list, download, replace, delete; an expired access token is refreshed once | `test/services/google_test.dart` | 2 | no |
| Database v3 (upgrade from a 1.0 file now also checks the medicine tables) and the medicine log (log, same dose twice, undo, pause, remove with its log) | `test/data/migration_test.dart` | +1 | no |
| Neon look: colour modes (red night mode keeps only red), heat colours, LED meters and graphs with unknown and missing values, the server dashboard at desktop / tablet / phone sizes with and without sensors (no overflow), the start page with summary, status bar and logging a dose | `test/ui/neon_test.dart` | 5 | no |

The widget tests found two layouts that overflowed on narrow screens (the
row of LED meters and long medicine names); both were fixed before the
release build.

Not testable here: a real Google account (the owner signs in), VLC on a
real phone (VLC for Android was run on the emulator, see below), VLC on
Windows (not installed on the development PC).

New in 1.1.0:

| Suite | File | Tests | Needs the lab |
|---|---|---|---|
| Wake-on-LAN (MAC, magic packet, network facts, relay commands incl. injection attempts, relay choice, wake flow, UDP send on loopback) | `test/services/wol_test.dart` | 17 | no |
| Container web addresses (ports, labels, host and shared networks, databases excluded, loopback-only) | `test/services/web_links_test.dart` | 14 | no |
| Database upgrade from a 1.0 file (schema v1 to v2) | `test/data/migration_test.dart` | 1 | no |
| Wake-on-LAN against the lab: detection, a relay sending a real magic packet (to the lab's own loopback), full wake through a relay | `test/integration/wol_lab_test.dart` | 3 | yes |

The Wake-on-LAN lab tests never send to a real network: the relay test sends
to the lab's own loopback address, and the full wake test replaces the
device's own UDP sender with a recorder.

| Suite | File | Tests | Needs the lab |
|---|---|---|---|
| Core helpers | `test/core/core_test.dart` | 26 | no |
| Database | `test/data/database_test.dart` | 11 | no |
| Parsers on captured server output | `test/services/parsers_test.dart` | 22 | no |
| Credentials, host keys, errors, alerts | `test/services/security_test.dart` | 17 | no |
| Native libraries load | `test/smoke_compile_test.dart` | 3 | no |
| UI (widget tests) | `test/ui/app_widgets_test.dart` | 6 | no |
| Terminal keyboard input (1.0.1) | `test/ui/terminal_input_test.dart` | 12 | no |
| Integration against the test lab | `test/integration/lab_test.dart` | 40 | yes |

The terminal input tests cover the Ctrl/Alt encoding, the soft-keyboard
client (keys that reach the platform before a reset are sent once,
backspace and word deletion, composed CJK text, emoji, resets only in typing
pauses), the wiring in the terminal screen through the real text-input
channel, and one test that reproduces the original bug in xterm 4.0.0's own
input widget ("  w", "  wh", "  who" become "wwhwho").

## Android emulator, end to end through the app's screens

The release APK was driven on an Android 11 (x86_64) emulator with adb and
uiautomator (scripts `emu_s*.ps1` in the toolchain folder, screenshots in the
toolchain `logs` folder). The emulator reaches the test lab as `10.0.2.2:2222`.

| Step | 1.0.0 | 1.0.1 | 1.1.0 (installed over 1.0.1) |
|---|---|---|---|
| Install and cold start | OK, 2.2 s | OK, 2.7 s | Upgrade install OK, version 1.1.0 reported by Android |
| Add the lab server in the UI, host key dialog shows the lab's fingerprint, trust, connect | OK | OK | Done in 1.0.1 before the upgrade; after the upgrade the server, its trusted host key and its password were still there and it connected |
| Overview with live data; server detail tabs (Overview, Hardware, Storage, Network, Services, Docker, Terminal, Files) | OK | OK | OK |
| Terminal: `whoami`, `tty`, `uname -sr` sent as fast key events | **Failed**: arrived as `whhohoami`, `ttty`, `unamme --sr` | OK | OK |
| Terminal: typing on the on-screen keyboard, keyboard Enter, keyboard Backspace | not run | OK | not repeated |
| Terminal: Ctrl on the extra-keys bar + keyboard `c` interrupts `sleep 30` | not run (Ctrl did not apply to keyboard letters) | OK | not repeated |
| Crash check (logcat `FATAL EXCEPTION`) | none | none | none |

1.0.1 was also run on an Android 9 emulator (the base of Fire OS 7 on the
Fire HD 10 Plus): install, start and the same screens, no crash.

### 1.8.0 on the Android 11 emulator

1.8.0 (x86_64 builds of the release code, versionName 1.8.0, versionCode
13) on fresh emulators, 12 December: chain_180 (21:07-21:43: S2, S19, the
new `emu_s23_terminal.ps1` and `emu_s24_v180.ps1`), probes chain_180e and
chain_180f (`emu_s25_probe.ps1`, `emu_s26_touch.ps1`), and with real finger
touches chain_180g / chain_180h (`emu_s28_fingers.ps1`, the last one with
the double-tap fix, 23:42-23:45).

**Finger touches.** `adb shell input` cannot test touch and hold on Android
11: its events carry no tool type, Flutter reports them as an unknown
device, and the terminal's long press (xterm's recognizer) takes touch
only. So the scripts write real touch-screen events to the emulator's
virtio multi-touch device (`/dev/input/event2`, 0..32767 for 1080 x 2400)
with `sendevent`, after `adb root` (the shell user gets "Permission
denied"); Android's pointer-location overlay showed such a touch at
90.5, 507.5 with pressure 0.50, as sent. One `sendevent` process takes
about 66 ms, too slow for the 300 ms double-tap window, so each tap of a
double tap is one prepared buffer of `input_event`s written in one go
(`emu_touch.ps1`). What the terminal did is checked on the lab itself:
the commands typed and pasted there create files whose names must come out
exactly.

| Check | Result |
|---|---|
| Terminal (item 9) | S28: touch and hold on the word HOLDWORD highlighted it while held, and on lifting the finger the menu offered Copy, Select all and Paste; Copy, then `touch /tmp/s28-` typed and the toolbar's Paste: the lab got `/tmp/s28-HOLDWORD`. A double tap on the word: no menu with the old code (found, fixed), with the fix the menu, and Copy and Paste gave `/tmp/s28-dHOLDWORD`. `touch /tmp/s28-abcdef` typed, a finger tap on its "c", then X typed: the lab got `/tmp/s28-abXcdef` (the cursor moved there). A finger tap with the keyboard closed opened it again. S23: the toolbar's Select all, Copy and Paste and the question before pasting several lines |
| Settings search (item 2) | S26: the search box above the tabs; "timeout" listed "Connect timeout · Servers · Connections", and the tap opened the Servers tab with Connections at its top |
| Check for updates (item 1) | S26: Settings > About > Updates > Check for updates asked GitHub (read only) and answered "HomeOps 1.8.0 is the newest version." (the newest release on GitHub was 1.7.0); the switch "Look for a new version once a day" on. A real update can only be tried with the next release |
| Notifications with sound (item 4) | S24: the channels `messages_sound` and `reminders_sound` with the sound `content://settings/system/notification_sound`; "Notifications on this phone come with a sound."; Send a test notification posted it on `messages_sound` |
| Music downloads (item 6) | S24 against the stand-in Navidrome: Album One downloaded with one tap ("Downloaded on this device"); the Downloaded tab "3 songs · 281 KB"; its songs marked Downloaded and played |
| Sleep timer (item 5) | S24: the sheet with End of this song; 15 minutes: "Sleep timer: 15 min left, then the music stops after the song."; turned off again |
| Crash check | no HomeOps crash, no FATAL exception and no Flutter error in the logs (only Impeller's OpenGL ES validation messages of this emulator, as before) |

Faults of the scripts on the way: S24's Settings steps looked for the
search box by a text the screen reader tree does not carry (a hint) and
later ended on another page; S25 tapped the tab bar while the keyboard
covered it; S26's first finger steps failed with "Permission denied"
(before `adb root`), and its Back key, pressed when no menu was open, left
the terminal. S26 and S28 replaced those steps.

### 1.7.0 on the Android 11 emulator

1.7.0 (x86_64 build of the release code, versionName 1.7.0, versionCode 12)
on a fresh emulator: S2 (lab server), S10, S14 and S16 against the
stand-in Home Assistant; S17 against the stand-in set to report nothing,
like the owner's Apple TV; S18 and S19 against the stand-in Navidrome; and
the new `emu_s20_v170.ps1` for the 1.7.0 list. The stand-in Home Assistant
now logs when each call arrived, so the pauses of the Bluetooth way could
be measured. Run 1: chain_170, 23:18-23:57 on 5 December (commit f039f76);
its last S20 section was repeated on its own (S21, 00:13-00:15), which
found the page jump of the looks (fixed); run 2: chain_170 again,
00:48-01:30 on 6 December (commit ba98159), which found the notification
without buttons (fixed). With that fix: chain_170b, 02:13-02:19 (S2, then
the new `emu_s22_media_buttons.ps1`: the buttons in the notification
panel and in Quick Settings, and the soft light switch), and chain_170c,
02:53-02:57 (S2, then `emu_s22b_lock_screen.ps1`: the lock screen; this
emulator image starts with the lock screen switched off, so S22b switches
the swipe lock on first and checks that the lock screen really shows).
Screenshots `v1*.png` in the toolchain logs.

| Check | Result |
|---|---|
| Apple TV way (item 1) | **Reset** asked "Delete the recorded way?", and after Delete the way was gone (the card offered "Record the way" again). Recorded Down, OK, **TV / Home**, Down: Home is in the steps; saved. The **Bluetooth** button then sent, after Settings and Up x12, the way in three pieces: `[down, select]` at 23:53:21.513, `home` at 23:53:22.525, `down` at 23:53:23.534, so **1.01 s after OK and 1.01 s after Home** (run 2: the same, 01:26:01.185, 01:26:02.197, 01:26:03.205). In S17 (stand-in like the owner's Apple TV) **Record again** opened Settings once, Up x12 once, 0 Back presses, and the new way was saved and sent |
| Music goes on by itself (item 2) | S18: First Song played, then the second started by itself (its stream asked, "played" reported). S20: Album One from First Song, then the **Home key and the screen off**: 16 s later the second and the third song had been asked for by the phone's player, and the system's media session said `active=true state=2` (paused at the end of the album, title Third Song); before that `state=3` (playing) with title Second Song (the same in run 2) |
| Lock screen and notification controls (item 3) | Android's media session belongs to HomeOps (`dumpsys media_session`), with the song's title; a media notification of HomeOps is there (`dumpsys notification`); the notification shade shows the song. Run 2 showed it **without buttons** (fixed, see above). With the fix, S22: the notification panel shows Previous, Play and Next; Next changed the song (Third Song to First Song, the album on Repeat all), Previous then started First Song again (the album's first song, as HomeOps' own Previous does), and the player played (`state=3`); Quick Settings shows the full player with the progress bar (00:03 of 00:06) and Previous, Pause, Next and Stop. S22b, on the lock screen (`mKeyguardShowing=true`): the song with Previous, Pause and Next; Pause paused (`state=2`), Next went from Second Song to Third Song, all while locked. The media keys reach HomeOps' player. audio_service 0.18.19 takes Android's hardware play and pause keys as a headset click, that is play / pause in turn, on purpose (its `AudioService.java`: Android sends a headset click as those keys), so with the album ended the "pause" key started it again and the "play" key paused it. Its own notification and lock-screen buttons use other key codes and arrive as exactly play or pause; HomeOps maps those to its own buttons (unit test in `music_test.dart`) |
| Speaker button (item 4) | "Speaker: this device. Opens the system's choice of speakers." opened Android 11's media output panel (`com.android.settings/.MediaOutputSlice` in front, HomeOps behind it); Back returns to the player |
| Looks and soft light (item 6) | Run 2, after a small scroll: Ocean picked, marked as chosen and Neon not, and **the page stayed** (Ocean at y 1178 before and after; in run 1 it jumped to the top). The soft light switch: in S20 the tap landed on the mini player, which half covered the switch's row, and opened the player (a fault of the script); S22 tapped it above the mini player: on to off and on again, the page stayed both times (y 1356). Back to Neon |
| App icon (item 5) | Run 2: App icon Sunset showed the note "The home screen shows "Sunset"", Android's launcher entry for Sunset was on and Classic's off, HomeOps kept running and marked Sunset as chosen; the launcher entry then started HomeOps; Classic again: chosen, Sunset off. (In run 1 and S21 the script did not get to the icons.) |
| The earlier checks (1.3 to 1.6) | S2: the lab server added through the screens, host key trusted, connected. S10: Home Assistant, devices, a switch confirmed, the Apple TV opening Neptune, scenes. S14: start page, servers summary and meters, Apple TV power confirmed, Purple confirmed, a colour of his own, a scene time. S16: tab order, start page, Messages from the bell with a way back, History, Calendar and Weather from "Today", medicines shown from their time and gone 4 s after logging, More -> Medicines and a past day, the Apple TV's now playing, volume, remote, recorded way and Bluetooth button, the 24-hour switch, the Apple Health card. S17: no Take a break, 12 greetings, YouTube and Neptune "sent". S18: account menu, night clock above the tab bar, Tasks, layout, music, users (admin, guest, admin again). S19: the full player, Play at the end of the album starts the last song again (in run 1 its first steps typed into the Music server form again, in run 2 they waited for the library while HomeOps showed another page: faults of the script, as in 1.6.0) |
| Crash check | no HomeOps crash, no FATAL exception and no Flutter error in the log, in both runs, in S21, S22 and S22b |

### 1.6.0 on the Android 11 emulator

1.6.0 (x86_64 build of the release code, versionName 1.6.0, versionCode 11)
on a fresh emulator: S2 (lab server), S10 and S14 (the 1.3 and 1.4.0
checks) and S16 (the 1.5.0 checks, now with 1.6.0's medicines) against the
stand-in Home Assistant; S17 (the 1.5.1 checks, now with 1.6.0's
recording) against the stand-in set to report nothing, like the owner's
Apple TV; and the new `emu_s18_v160.ps1` against a stand-in Navidrome on
the PC (`tool/fake_subsonic_server.dart`, reached as `10.0.2.2:14533`; a
made-up library whose songs are a real 6-second WAV tone), then
`emu_s19_player.ps1` for the full player. The final run is chain_160's
third (19:07-19:42 on 2 December, commit 42e288f), after a follow-up
run (chain_160b, 16:04-16:31) and a player check (chain_160d, 18:20-18:30);
screenshots `v1*.png` in the toolchain logs.

| Check | Result |
|---|---|
| Medicines (item 3) | At 15:35 and 16:19 the start page showed the morning dose of a test medicine and not the night one; at 19:24 (after 19:00) both; logged, a dose said "taken at …" and was gone after 4 s; More -> Medicines opened the history above the More page; a past day opened its editor, a dose was ticked and Done closed it |
| Apple TV recording (item 2) | Against the stand-in set to report nothing, like the owner's Apple TV: **Record again** opened Settings once, sent Up x12 once and no Back (0 Menu presses); the way (Down, OK) was saved and the card's **Bluetooth** button sent it. With the stand-in that reports (S16): now playing, Volume +, the remote's Up, Record the way saved, the Bluetooth button (Settings opened, the way sent). YouTube and Neptune: "sent", no error line |
| Account picture (item 10) | The round picture where Add server was; its menu: Users, Add server, Arrange pages, Settings |
| Night clock (item 4) | Opened from the start page's clock: no tab bar; closed with x: the tab bar back |
| Tasks (item 5) | The Calendar page shows the Tasks card |
| Layout (item 7) | Settings -> Layout -> "Move Music up": Music in the tab bar, Files moved to More |
| Music (item 13) | Signed in to the stand-in Navidrome; Album One with its three songs; a tap on First Song played the three 6-second tones one after another (3 streams; "now playing" and "played" reported for each); the mini player, then the full player with play / pause, next, shuffle, repeat, the speaker "This device" and Up Next, on a solid black background (after the fix; S19 at 1, 3, 6 and 10 s, and S18); "Close the player" is the small grabber at the top (its own 252 x 84 button for a screen reader) and closes it; Play at the end of the album starts the last song again (the stand-in got its "now playing" and "played" reports: 3 songs streamed, 5 "played" reports in the final run). In the final run S19's second tap on "Music" hit the page's "Music server" button, so its sign-in steps typed into that form (a script fault); it reached the player through the mini player |
| Users (item 9) | The admin's sign-in set up (name, user name, password twice); a user "Guest" with the guest list; switched to the guest: only Overview, Home and Servers in the tab bar, no medicine row, no bell; back to the admin with the password |
| The earlier checks (1.3 to 1.5.1) | S2: the lab server added through the screens, its host key trusted, connected. S10: Home Assistant connected, devices added, a switch confirmed by the device (the screenshot shows "On (confirmed)"; the script's own text check missed the line), a deaf switch "not confirmed", the Apple TV opening Neptune, Good night with Undo and the night clock, Good morning with the calendar and tasks, Messages and Rules; in landscape the sidebar now also lists Music, so Weather and Docker are below its visible part (the script expected them in view). S14: the start page, the glass bar, the servers summary and its meters, the Apple TV's power confirmed, Purple confirmed, a colour of his own saved, a scene time saved. S16: the tab order, the start page, Messages from the bell with a way back, History, Calendar and Weather from "Today", the 24-hour switch and the Apple Health card (as before, the Undo bar had closed before the script's tap). S17: no Take a break, 12 greetings in Rules |
| Crash check | no HomeOps crash, no FATAL exception and no Flutter error in the log (the emulator's GPU logs Impeller errors for the gradient shader it cannot run, see "What the 1.6.0 runs found") |

Found with the emulator and fixed in the app (see "What the 1.6.0 runs
found"): in the first run (10:53-12:05) the message bar that never closed,
which also covered the Apple TV's Remote button so that S16 and S17 could
not open the remote, and More -> Medicines, which opened the history below
the More page, so the script's tap on a day landed on the More page's
Activity tile; in the follow-up run (16:04-16:31) the full player showing
the page behind it. Faults of the test scripts, fixed along the way: a
name at the start of a line inside a multi-line screen-reader node (`^`
only matches the first line); the sign-in dialog, which moves when the
keyboard closes (the fields are now found again before typing); taps only
above y=1800 while the Remote button sits at y=1854; the mini player's
label after its song text. In the second run the emulator was restarted
by hand during S14 (15:29), so that run's scene-time step failed; it
passed in the first and the final run.

### 1.5.1 on the Android 11 emulator

1.5.1 (x86_64 build of the release code, versionName 1.5.1, versionCode 10)
on a fresh emulator: S2 (lab server), S10 and S14 (the 1.3 and 1.4.0
checks) and S16 (the 1.5.0 checks) against the stand-in Home Assistant;
then the stand-in was restarted with `--silent-apps
YouTube,Neptune,Settings`, so that its Apple TV behaves like the owner's
(an app that only opened, and Settings, are never reported), and the new
`emu_s17_v151.ps1` ran (chain_151 19:41-20:05, 1 December; the emulator
part again in chain_151e 20:41-21:06, see below, where S2, S10, S14, S16
and S17 all passed; screenshots `v151_*.png` in the toolchain logs).

| Check | Result |
|---|---|
| No Take a break | not on the start page, not in Messages → Rules |
| Greetings | Rules shows Good morning (7:30 AM, every day), Have a nice day (9:00 AM, weekdays), Remember to eat dinner (8:00 PM) and Good night (10:30 PM) as "Greeting in "Today" (no notification)"; Movie time stays a message at set times. At 8:02 PM "Today" greeted with "Remember to eat dinner" in place of "Good evening" |
| Apple TV that reports nothing | after the stand-in's restart HomeOps connected again by itself; YouTube: "→ Opening YouTube: sent, the Apple TV accepted it" in blue, the request reached the stand-in, no error line; Neptune: "Opening Neptune: sent", the request reached the stand-in, no "already open" |
| Bluetooth way | "Record the way": HomeOps opened Settings twice (before and after the Back presses), "Recording." with "→ Settings opened at the top (sent; the Apple TV does not report its screen)" and the **Start here** button; Down and OK recorded and saved; then the card's **Bluetooth** button sent the way (`[down, select]`) and said "steps to Bluetooth sent" |
| The 1.3, 1.4.0 and 1.5.0 checks | S10 and S14 with every section passing (among them the Apple TV power button: asleep, confirmed by the Apple TV, the card "asleep"; Purple confirmed by the bulb; a scene time and the rules list). S16 in chain_151e: the tab order, the start page (no recent activity, the medicine row, 12-hour times, the server meters), Messages from the bell with a back arrow and the folded sections, History, Calendar and Weather from "Today" with a way back, a medicine logged in "Today" ("1/2") and a past day filled in, the Apple TV's now playing, Volume + and the remote's Up at the stand-in, Record the way saved ("Way: Settings, then ↓ OK") and the card's Bluetooth button (Settings opened, the way sent), the 24-hour clock switch and the Apple Health card ("Connect it in HomeOps on your iPhone"). As in 1.5.0 the script's tap on Undo came after the note had closed |
| Crash check | no HomeOps crash, no FATAL exception, no Flutter error in the log |

Found with the emulator, a fault of the test script (no app change): in
chain_151, S16 swiped the waiting message away; "Today" then had no
reminder line (greetings are no longer upcoming messages), so Android
merged the weather row's tap into the card's accessibility node, and the
script tapped that node's centre, which is the **Movie time** scene
button. The scene ran (its Apple TV step said "Opening Neptune: sent" in
blue, as intended) and switched to Home, where `^Home` matched the "Home
settings" button, so the rest of S16 ran on the wrong page. A finger on
the weather row opens Weather as before. The script now taps the row
itself and selects the Home tab by its exact name; chain_151e ran the
emulator part again on the same build (S2, S10, S14, S16, S17).

### 1.5.0 on the Android 11 emulator

1.5.0 (x86_64 build of the release code, versionName 1.5.0, versionCode 9)
on a fresh emulator: S2 (lab server), S10 (stand-in Home Assistant, the 1.3
checks), S14 (the 1.4.0 checks) and the new `emu_s16_v150.ps1`
(chain_150b 01:20-01:41, 1 December, then on the final build chain_150d
09:30-09:53; S14 also in chain_150c; screenshots `v150_*.png` in the
toolchain logs).

| Check | Result |
|---|---|
| Tab bar | Overview, Home, Servers, Files, More, in that order; Services is not in the bar (it is in More) |
| Start page | no Recent activity; the medicine row in "Today"; times on the 12-hour clock ("Next: Good morning 7:30 AM", the status line "1:37:24 AM"); the servers' lines with LED meters for CPU, RAM, disk and temperature |
| Messages | open from the bell with "Back to Overview" while the Overview tab stays selected; "Upcoming today" and "History" folded; History opens with its period and kind drop-downs; back returns to Overview. chain_150d: a waiting message was swiped away and the note with **Undo** appeared (the script's tap on Undo came after the note had closed; the widget test taps Undo and the message comes back) |
| Calendar | opens from "Today" with a back arrow: the month grid (December 2026, today marked), the note to sign in to Google first (no Google account here), the next month |
| Weather | opens from "Today" with a back arrow |
| Medicine | "Test medicine" added (morning and night): two chips in "Today"; a tap on the morning chip logged it ("taken at 1:37 AM"); in the history, yesterday opened the day editor and the night dose was ticked with a PM time |
| Apple TV | the card showed what was playing (YouTube, Playing) with back / forward 10 s, previous / next, play / pause and Volume − / +; Volume + reached Home Assistant (`volume_up`); the remote's arrows and OK, Up reached it; "Record the way": HomeOps opened Settings at the top on the stand-in Apple TV, Down and OK were recorded and saved; the card then had a **Bluetooth** button, and one tap opened Settings again and sent the recorded way (`[down, select]`) |
| Settings | the "24-hour clock" switch; Accounts: the Apple Health card, on Android with "Connect it in HomeOps on your iPhone" |
| The 1.3 and 1.4.0 checks | S10 and S14 as in 1.4.0: Home Assistant set-up, confirmed and not confirmed switching, Apple TV apps, Good night with Undo and the night clock, Good morning, messages and rules, landscape sidebar; the start page and the Servers meters; the Apple TV power button ("✓ Asleep (the Apple TV confirmed)", the button then "Turn on", the card "Available · asleep" in chain_150d) and the bulb's colours (Purple "(confirmed)" by the bulb, the colour picker, My colours); a scene time ("At 7:00 PM, every day") and the rules list. In chain_150b the two notes were gone before the check looked (they stay 8 s, and a screen dump of the taller 1.5.0 page takes 2-3 s); S14 now looks for them right away, and chain_150c found both |
| Crash check | no HomeOps crash, no Flutter error in the log |

Found with the stand-in: after the Apple TV went to sleep, the card's
status line still said "Neptune is open" while the power button said
"Turn on", because the stand-in keeps the app name of a sleeping Apple TV
(the real Home Assistant may do the same in standby). Fixed before the
release build: the card says "asleep" whenever the Apple TV reports off or
standby (widget test, and S14 in chain_150d).

### 1.4.0 on the Android 11 emulator

1.4.0 (x86_64 build of the release code, versionName 1.4.0, versionCode 8)
on a fresh emulator: S2 (lab server), S10 (stand-in Home Assistant: set-up,
tiles, confirmed / not confirmed switching, Apple TV app, Good night with
Undo and the night clock, Good morning, messages, landscape sidebar), S12
(backups), S13 (glass, settings tabs, sliding) and the new
`emu_s14_v140.ps1` (chain_140 11:14-11:48 and chain_140b from 12:00, 30
November; screenshots `v140_*.png` in the toolchain logs).

| Check | Result |
|---|---|
| Start page | the clock (ticking) and the calendar (MON 30) in "Today", the servers summary ("lab · CPU 0 % · RAM 4 % · disk 0 %", containers, "Meters"); no Summary card, no "All clear" card; "Needs attention" shown for the lab's one failed service |
| Clear glass with content behind the tab bar | the page behind the labels is softened, between them it stays clear; the bar still changes with the page (S13: bar 8, page 10.7) |
| "Meters" | chain_140: a tap on the middle of the summary card hit the server line and opened the server (as it should for that line); "Meters" is now its own button and every server line its own screen-reader button. chain_140b: the button sat under the floating status line, so the tap landed there. chain_140c: see below. (The widget test taps "Meters" and finds the Servers page with the meters and the list toggle.) chain_140c (`emu_s15_servers.ps1`, same build, emulator disks on D:): "Meters" opened the Servers page (tab selected) with the all-servers meters and the lab's meter card with its menu; "Show as a list" showed the list with the address, "Show the meters" went back; a tap on the lab's line in the summary opened the lab; no crash |
| Bulb sheet | Whites (6, within the stand-in bulb's 2000-6500 K), Colours (12), My colours; Purple confirmed by the bulb; the picker made #FF8000 and it was saved (both passes) |
| Apple TV power | chain_140b: the Apple TV was playing Neptune (S10); the power button showed "Putting the Apple TV to sleep…", then "✓ Asleep (the Apple TV confirmed)" and the button turned to "Turn on" ([`v140_08_atv_after.png`]) |
| Scene time | chain_140b: Movie time → "When it runs" ("Only when you tap it") → Time: the dialog with Time / Sunrise / Sunset and "Run it by itself" → Save: "At 19:00, every day · Reminds you, with a Run button"; Messages → Rules lists it |
| Crash check | chain_140b: no HomeOps crash, no Flutter error in the log |

Note on chain_140: at 11:42 Android's own services on the emulator
restarted (the uiautomator tool failed in `registerUiTestAutomationService`,
new low process ids; HomeOps was closed with them, with no HomeOps error in
the log) while drive C: was down to 3.4 GB because Windows had grown its
page file to 19.5 GB. chain_140b ran with less load (no test run or Gradle
while the emulator was up).

### 1.3.1 on the Android 11 emulator

The emulator draws with Impeller's **OpenGL ES** backend, the kind of
device on which the owner saw 1.3.0's glass show a still, mirrored picture
of the top of the screen. 1.3.1 (x86_64 build of the release code) was
installed over 1.3.0 ("Success", versionName 1.3.1, versionCode 7); S2, S10
(stand-in Home Assistant) and S12 ran again, then `emu_s13_v131.ps1`
(chain_131, 30 November, 00:38 to 00:52; screenshots `v131_*.png` in the
toolchain logs).

Glass check: Liquid Glass at **Clear**, the long Settings → Servers tab,
a screenshot, the page scrolled by about 400 pixels, a second screenshot,
then the average colour change (0 to 255) inside the bar and in the page
just above it.

| Check | Result |
|---|---|
| Clear glass shows the page that moves behind it | 1.3.1: bar 8.7, page above 10.7: the bar changes with the page. The same check on the 1.3.0 build (chain_131b, fresh emulator): bar **0**, page 17; its screenshot shows an upside-down copy of the page title and bell inside the bar ([`screenshots/glass-1.3.0-mirrored.png`](screenshots/glass-1.3.0-mirrored.png)) |
| "Reduce transparency" is solid | bar 0, page above 10.4: nothing shows through ([`screenshots/glass-1.3.1-reduce-transparency.png`](screenshots/glass-1.3.1-reduce-transparency.png)) |
| Settings tabs on the phone | all five across the screen (216 pixels each); Security shows SSH keys and host keys only, About the licences |
| Slide along the tab bar from Overview to Servers | Servers opens when the finger is lifted |
| Touch and hold Overview, then slide (drifting upwards) to Home | Home opens |
| A tap on Overview | Overview opens |
| S10 again (Home page, switching confirmed / not confirmed, Apple TV, Good night with Undo and no night clock after Undo, Good morning, Messages, sidebar) and S12 (Backups: status file OK, last success) | OK |
| Crash check (logcat) | no FATAL EXCEPTION, no Flutter errors |

### 1.3.0 on the Android 11 emulator

x86_64 build of the release code (`build_android.bat x64test`), fresh
emulator; its writable disks on C: (the USB drive stalled under them on
28 November at 20:50). The lab server was added through the app's screens.
Home Assistant was the stand-in `tool/fake_ha_server.dart` on the PC
(`10.0.2.2:18123` from the emulator): its devices answer 6 s after a
command, socket 3 never answers. Scripts `emu_s10_v130.ps1` and
`emu_s12_backups.ps1`, screenshots `v130_*.png` and `s12_*.png` in the
toolchain logs. Final runs: chain_130e and chain_130f (28 November, 23:29
to 23:46).

| Check | Result |
|---|---|
| Install and cold start | OK, 2.5 s; no crash, no Flutter errors in the log |
| Phone tab bar Overview · Home · Servers · Services · More; Today card and bell on the start page | OK |
| Home page before set-up ("Connect Home Assistant", scenes shown) | OK |
| Set up through the app's own screen (address and token), connected "via home Wi-Fi" | OK |
| Add devices from Home Assistant's list: bulb, Apple TV, Echo, three sockets | OK |
| Device tiles with the real states (Bulb ON · 80 %, Socket 1 ON, Socket 2/3 OFF), each one screen-reader button ("Socket 2, OFF") | OK |
| Tap Socket 2: "Switching on…", then "On (confirmed)" after the device answered | OK |
| Tap Socket 3 (never answers): stays OFF, "Not confirmed – check the device" | OK |
| Echo: "Song / Artist, Playing · on Echo 1" with previous / pause / next / volume | OK (screenshot) |
| Apple TV: Neptune → "Neptune is open" only after the Apple TV reported it | OK |
| Good night (asks first): "All 6 steps done" (devices off confirmed, socket 3 "already off (confirmed)", red night mode, night clock); Undo → "Undone: everything is back as before", full colour, devices back, no night clock | OK. In the first run the night clock still opened after Undo: fixed |
| Good night again without Undo: the dim red night clock opens when the sheet is closed | OK |
| Good morning: morning view with calendar and tasks | OK |
| Messages and Rules (medicine rule, quiet hours) | OK |
| Phone sideways: sidebar with Home, Weather, Messages, Docker | OK |
| Backups tab of the lab: Find backups lists the lab's status file and its dpkg-db-backup timer; the status file watched: "OK", "Last success Sat 28 Nov 20:50" | OK (in the first runs the test script had not created the lab's status file) |

### 1.2.1 on the Android 11 emulator

Fresh emulator (cold start 2.8 s), the lab server added and trusted through
the app's screens (`emu_s2_add_server.ps1` now reads the form fields from
the screen: they were at the same positions as before the font change), then
`emu_s9_v121.ps1` (screenshots `v121_*.png` in the toolchain logs):

| Check | Result |
|---|---|
| Glass tab bar on the start page | One accessibility button per section (Overview, Servers, Services, More), Overview `selected=true`; after tapping Servers, Servers is selected and Overview not |
| Pages under the glass | The start page and the server dashboard scroll on underneath the bar, visible through it; the status line floats in glass above the bar |
| Fonts | Inter everywhere; the wide font only on Summary, CPU Overview, Memory, Disks, Network and the other metric panels |
| More page | Glass sheet with the six sections; Settings opens from it |
| Phone held sideways (914 × 411 points) | The tab bar is replaced by the floating glass sidebar |
| Crash check | No FATAL EXCEPTION in logcat |

### 1.2.0 on the Android 11 emulator

Fresh emulator, the lab server added and trusted through the app's screens,
VLC for Android 3.7.2 (x86_64 build from videolan.org) installed
(scripts `emu_s7_v120.ps1`, `emu_s8_v120b.ps1`; screenshots `v120_*.png`,
`v120b_*.png` in the toolchain `logs` folder).

| Check | Result |
|---|---|
| Start page with live data: quick actions, All clear / Needs attention, Summary meters, server card with LED strips, status bar ("1 server · 1 online · 2 containers running · 1 alert") | OK |
| Server dashboard: meters (CPU, MEM, DISK, TEMP shows "n/a" because the lab has no sensor, LOAD), CPU Overview, Memory, Disks / Network / Thermals ("Unavailable") / Load / Uptime / Swap panels | OK |
| Add a medicine through the medicines list | OK |
| Red night mode (Settings → Colour mode) recolours the whole app; back to full colour | OK |
| Settings → Sync shows "Sign in with Google" (the build contains the Google client) | OK |
| Play: tap `~/Media/test-tone.wav` on the lab → VLC opens; HomeOps shows its "HomeOps is streaming" notification and the Streaming banner; Stop removes both | OK (first run: VLC first asked for Android's file access on its own first start) |
| Second run (after the fixes), VLC's storage access granted beforehand with adb: tap the file → VLC plays it in the background and holds an established TCP connection to 127.0.0.1 (HomeOps' stream server), read from `/proc/net/tcp` by VLC's user id; banner and Stop OK | OK (1 connection) |
| Second run: log a dose by tapping its own button ("Test medicine, taken at 02:48"), tap again to undo | OK |
| No crash (`FATAL EXCEPTION`) in logcat | none (both runs) |

The first run also found four small problems, fixed before the release
build: a dose button was not its own element for screen readers (the whole
card read as one button), "Memory Utilization" was cut on phones, the
uptime panel showed an empty LED strip, and the empty-state medicine card was
wider than the welcome text.

The 1.1.0 emulator run used an x86_64 build of the same code
(`build_android.bat x64test`); the released APK is ARM only and an emulator
on this PC cannot run ARM code. Its contents were checked instead: signed
with the release key (v2), version 1.1.0 (3), native code for arm64-v8a and
armeabi-v7a only.

## Windows (1.1.0)

- Build starts, window title "HomeOps", a second start only brings the first
  window forward, closes cleanly.
- Installer: silent per-user install (26 files, Start menu shortcut,
  uninstall entry version 1.1.0, `HomeOps.exe` version 1.1.0+3), the
  installed app starts, the uninstaller removes files, shortcut and entry.

Screenshot of the 1.0.1 terminal check: [`screenshots/android-terminal.png`](screenshots/android-terminal.png).

## What was tested against a real Linux system

The integration tests run the app's own services (the same code the UI calls)
against **HomeOpsTestLab**, a disposable Ubuntu 24.04 WSL 2 system on the
development PC with real OpenSSH 9.6, systemd and Docker 29
([`testlab/README.md`](../testlab/README.md)). They do not use mocks.

- **Connections and host keys:** first-use approval with the fingerprint
  checked against `ssh-keygen -lf`; reconnect without prompting; background
  connections never trust an unknown key; rejecting a key stores nothing; a
  changed key is blocked, logged and not offered as a simple approval; wrong
  password is an authentication failure that is not retried; a closed port is
  reported offline with a retry scheduled; a failing primary address falls back
  to the alternate one and remembers it; the discovery probe reads the same
  host key without logging in.
- **sudo:** commands run as root through sudo with the password on stdin (the
  password does not appear in `ps` output); passwordless sudo works.
- **Key authentication:** generated Ed25519 key installed like `ssh-copy-id`
  (idempotent, `~/.ssh` 700 and `authorized_keys` 600); imported
  passphrase-protected OpenSSH key; PEM RSA key (rsa-sha2 signatures, which
  OpenSSH 9 requires); ECDSA key; unknown key rejected.
- **Monitoring:** metrics and rates from two samples, cross-checked with
  `hostname`, `/proc/meminfo`, `nproc` and `df` on the server; works for a user
  without extra rights.
- **Docker:** listing with health, compose project, ports and live stats;
  restart, stop and start each verified with `docker inspect`; logs, live log
  follow, inspect with environment values masked (and revealed on request);
  invented container ids refused; a user without Docker access gets an
  explanation; automatic sudo fallback for a user outside the `docker` group.
- **systemd:** listing; start, restart, stop, enable and disable through sudo,
  each verified with `systemctl is-active` / `is-enabled`; status and journal;
  a user without rights gets a clear message and nothing changes; a wrong sudo
  password is reported (and not echoed) and nothing changes; invented unit
  names refused.
- **Files:** create, rename (never overwriting), copy, move, chmod, symlinks,
  search and recursive delete; protected system folders cannot be deleted;
  atomic text saves keep permissions and leave no temporary files; a
  conflicting edit on the server is detected (also when the size is
  unchanged); Windows line endings preserved; binary files refused by the
  editor; 48 MiB upload and download verified with SHA-256 on both ends; no
  silent overwrite on either side; cancelled uploads and downloads leave no
  partial files; folder download is a valid `.tar.gz`.
- **Terminal:** a real PTY (`/dev/pts/N`), command output, UTF-8 output,
  Ctrl+C interrupting a running command, resize reported by `stty size`, two
  tabs on one connection.
- **Offline and recovery:** sshd stopped in the lab while connected: the
  disconnect is detected, the last metrics and container list stay visible and
  are marked as cached, and after sshd is started again the app reconnects and
  logs "Went offline" and "Back online".

## What was not tested

- The user's real servers (homeserver, homeserver2, C1) were not contacted.
- Tailscale discovery was tested only with captured JSON (parsers), not
  against a live tailnet or the Tailscale API.
- mDNS discovery and the LAN scan were not run against a network.
- Temperature sensors: the lab (WSL) exposes none, so sensor parsing is
  covered only by unit tests with sample `hwmon`/`thermal` output.
- The Android APK was tested on Android 11 and 9 (x86_64) emulators (see
  above), 1.3.0 on Android 11 only: the Android 9 emulator image no longer
  boots on the development PC (boot loop, its first-stage init does not
  find the `/vendor` disk; `diag_api28.ps1` in the toolchain), so the
  frosted-glass fallback, notifications and the background check on
  Android 9 (Fire HD 10 Plus) are untested. The owner has used 1.0.x to
  1.2.1 on his devices with his servers (Wake-on-LAN, the web-page links
  and the Google sync confirmed working); 1.3.0 has not been on a physical
  device yet (also not the new glass and its smoothness, or how the phone
  delivers notifications while HomeOps is closed).
- Google sign-in and Google Drive were tested against local stand-ins that
  behave like Google (token endpoint with PKCE check, Drive app folder);
  a real Google account was not used on this PC. The same for Google
  Calendar and Tasks (recorded-style answers).
- 1.3: the real Home Assistant, the HomeMate devices (in Smart Life), the
  Echos and the Apple TV were not used; Home Assistant was replaced by a
  stand-in that speaks its WebSocket API (`test/support/fake_ha.dart`).
  Whether Alexa Devices reports "now playing" for the owner's Echos and
  whether the Apple TV lists Neptune can only be seen on his setup. The
  backup checks ran against captured `systemctl` output and a status file
  in the test lab, not against the owner's backup jobs. Open-Meteo was
  not called (recorded answers).
- The iPhone app (since 1.4.0) is built by GitHub Actions on a Mac
  (1.5.0: macOS 26 with Xcode 26.6, on an Intel Mac because no
  Apple-silicon Mac could be had that night); the IPAs' SHA-256 is checked
  against the Mac's. It was not run on an iPhone or the iOS simulator here:
  the sign-in in the in-app browser, the Google Drive sync and Calendar on
  the iPhone, Apple Health (Medications on iOS 26, sleep) and whether the
  "-health-test" IPA keeps its Health permission after Sideloadly are
  untested. Only the Dart side of Apple Health is tested, with a stand-in
  for the iPhone side.
- 1.6.0: the Apple Health check reads real code-signature and profile
  bytes in the tests (binary-wrapped samples), but not an IPA signed by
  Sideloadly on an iPhone: what the owner's copy really carries is what
  its "Checked on this iPhone: ..." line will show. The Apple TV recording
  (Settings and Up x12 only) ran against the stand-in Home Assistant, not
  the real Apple TV. The music ran against a stand-in Navidrome (the
  Subsonic API with a real token check, a real 6-second WAV tone played on
  the emulator) and a stand-in Home Assistant, not the owner's Navidrome;
  the Apple TV playing a song through Home Assistant (AirPlay) and an Echo
  connecting by Bluetooth were not tried. HomeOps Web was tested on
  127.0.0.1 with the `Tailscale-User-Login` header set by the tests, not
  through a real Tailscale Serve.
- 1.5.1: the Apple TV fixes ran against the stand-in Home Assistant set to
  report nothing, like the owner's Apple TV (unit tests and emulator S17),
  not against the real one. Open on the real Apple TV: whether Settings
  opens on its list after the Back presses (tvOS reopens Settings on the
  page it was left on), and whether opening Settings again ends the screen
  saver that extra Back presses on the Home screen can start. The Apple
  Health changes (two steps, the permission check, the step memory) are
  tested only with a stand-in for the iPhone side.
- 1.5.0: the Mount button ran only against the lab's image file, not
  against the owner's drive on homeserver2 (its fstab line uses `ntfs-3g`
  and `nofail`; the lab's uses ext4 on a loop device). The Apple TV remote,
  volume and the Bluetooth way ran against the stand-in Home Assistant, not
  the owner's Apple TV (the real Settings list and how fast it reports that
  Settings closed are open). The calendar's add / change / delete ran
  against recorded-style Calendar API answers, not a real Google Calendar.
- The Windows app was started on the development PC up to 1.3.0 (smoke
  test, installer test, and in 1.0.1 a terminal test through window
  messages); the other screens are covered by widget tests. 1.3.1 was only
  built and packaged: since 29 November the owner's own HomeOps is installed
  and in use on that PC, and a test build would open his data and contact
  his servers (the smoke and installer tests now skip by themselves there).
- The glass fix was checked on the Android 11 emulator, which draws with
  OpenGL ES (the 1.3.0 fault reproduced there, see "1.3.1 on the Android 11
  emulator"); not on a real phone yet.
- 1.8.0: an update from inside the app can only really happen from 1.8.0
  to the next release: the Android installer step, the Windows Setup
  closing and reopening HomeOps and the website update from the app were
  tested with stand-ins (unit tests, the lab test with the real core), not
  end to end; a full update on the emulator is not possible either (the
  release APK is ARM only, the emulator x86_64 without ARM translation).
  The terminal's touches ran on the emulator with injected touch-screen
  events, not with a finger on a real phone; the iPhone's notifications,
  background checks and the space-bar trackpad were not tried on an
  iPhone. Home Assistant devices going offline ran against the stand-in
  Home Assistant, the downloads and the sleep timer against the stand-in
  Navidrome. Which of the owner's phones was silent before is not known,
  so its own notification settings were not seen.

## Performance note

`tool/sftp_bench.dart` measures SFTP throughput per cipher in an AOT build
against the lab (loopback, 32 MiB):

| Cipher | Upload | Download |
|---|---|---|
| chacha20-poly1305 (HomeOps default) | 17.8 MB/s | 14.3 MB/s |
| aes128-ctr + hmac-sha2-256-etm | 6.4 MB/s | 6.0 MB/s |
| aes128-gcm | 0.8 MB/s | 0.8 MB/s |
| aes256-gcm (dartssh2 default) | 0.7 MB/s | 0.7 MB/s |

HomeOps therefore prefers chacha20-poly1305. Over a real network the link
speed may be the limit instead.

## Running the tests

```
flutter test --exclude-tags lab     # everything that needs no lab
flutter test test/integration       # lab tests (skipped if the lab is down)
flutter test --concurrency=1        # everything
```
