# Building HomeOps

The app is one Flutter project. Version and build number come from
`pubspec.yaml` (`version: 1.0.0+1`).

Required for every platform: Flutter 3.50.x (stable, Dart 3.14) and
`flutter pub get`.

## Windows

### With Visual Studio 2022 (normal setup)

Install Visual Studio 2022 with the "Desktop development with C++" workload
(it includes the ATL headers that `flutter_secure_storage` needs), then:

```
flutter build windows --release
```

The app is written to `build\windows\x64\runner\Release\`.

### Without Visual Studio (how the release in `releases/` was built)

The development PC has no administrator rights, so Visual Studio could not be
installed. The release was built with a portable toolchain instead:

- MSVC 14.44 and Windows SDK 26100 downloaded with
  [portable-msvc.py](https://gist.github.com/mmozeiko/7f3162ec2988e81e56d5c4e22cde9977),
  plus the ATL headers and libraries (`fetch_atl.py`)
- CMake 4.x and Ninja
- a small `vswhere.exe` stand-in (`tool/windows_toolchain/vswhere_portable.c`)
  so Flutter's native-assets step finds the compiler

`scripts\build_windows.bat` lets `flutter build windows` generate its
ephemeral files, then configures the same CMake project with Ninja, builds
`flutter_assemble` first and installs to `build\windows\ninja-x64\runner\`.
It also copies the Visual C++ runtime DLLs next to `HomeOps.exe`, so the app
runs on PCs without the VC++ redistributable. The paths at the top of the
script point at the toolchain folder on the development PC; adjust them on
another machine.

Two Flutter tool adjustments were needed on that PC and are not part of the
project:

- Windows Developer Mode is off, so plugin symlinks fail with error 1314.
  `flutter_tools/lib/src/flutter_plugins.dart` was patched to fall back to
  directory junctions. With Developer Mode on, no patch is needed.
- `ProgramFiles(x86)` is pointed at the folder with the `vswhere` stand-in
  while building.

### Package

```
powershell -ExecutionPolicy Bypass -File scripts\package_windows.ps1
```

creates `releases\HomeOps-Windows-<version>-Setup.exe` (Inno Setup 7, per-user,
no administrator rights) and `releases\HomeOps-Windows-<version>-portable.zip`.
Set `ISCC` to the path of `ISCC.exe` if Inno Setup is installed elsewhere.

The executables are not code-signed. Signing needs a code-signing certificate
(for example from a public CA or Azure Trusted Signing) and `signtool sign`
on `HomeOps.exe` and the setup file.

## Android

Requirements: JDK 17 or newer, the Android SDK with platform 36, build-tools
36.0.0, NDK 28.2.13676358 and CMake 3.22.1 (the `jni` plugin builds native
code). Gradle 9.5 and the Android Gradle Plugin are downloaded by the wrapper.

### Release signing

Create a keystore once and keep it safe: every later update must be signed
with the same key, or Android refuses to install it over the existing app.

```
keytool -genkeypair -keystore homeops-release.jks -storetype PKCS12 -keyalg RSA -keysize 4096 ^
  -validity 10000 -alias homeops -dname "CN=HomeOps, O=HomeOps"
```

Then create `android\key.properties` (it is git-ignored):

```
storePassword=<password>
keyPassword=<password>
keyAlias=homeops
storeFile=C:/path/to/homeops-release.jks
```

Without this file the release build is signed with the debug key and Gradle
prints a warning.

For the release in `releases/` the keystore was generated with a random
password by `make_keystore.ps1` and is stored, together with its
`key.properties`, in `%USERPROFILE%\homeops-signing\` on the development
PC. Back up that folder.

### Build

```
flutter build apk --release
```

(`scripts\build_android.bat` does the same with the development PC's
toolchain.) The universal APK (arm64-v8a, armeabi-v7a, x86_64) is
`build\app\outputs\flutter-apk\app-release.apk`. Check the signature with
`apksigner verify --print-certs`.

## iOS

### Without a Mac: GitHub Actions (used since 1.4.0)

`.github/workflows/ios.yml` (at the repository root) builds the app on a
GitHub-hosted Mac (`macos-26`, Xcode 26), free for public repositories. It
runs on every push to `main` that changes the app, or by hand (Actions →
"iPhone app (unsigned)" → Run workflow):

1. checks out the repository (read-only token, no credentials kept),
2. clones Flutter 3.50.1 (`git clone --depth 1 --branch 3.50.1`),
3. `flutter pub get` and `flutter build ios --release --no-codesign`,
4. zips `build/ios/iphoneos/Runner.app` into `Payload/` as
   `HomeOps-iOS-<version>-unsigned.ipa` and uploads it as the run's
   artifact (kept 90 days), with its SHA-256.

No Google sign-in settings are passed (they are not stored on GitHub), so
Google Drive sync is off in this build. The unsigned IPA is installed with
Sideloadly and a free Apple ID (`releases/INSTALL.md`, "iPhone"). The
release assets on GitHub are uploaded from the development PC; the workflow
itself only has read access.

### On a Mac

An iOS build needs a Mac with the Xcode version that Flutter 3.50 supports
(`flutter doctor` checks it), CocoaPods, and an Apple ID. It cannot be built
on Windows.

1. Copy the project to the Mac and run `flutter pub get`, then
   `cd ios && pod install`.
2. Open `ios/Runner.xcworkspace` in Xcode. Under *Signing & Capabilities*
   choose your team and, if needed, change the bundle identifier
   (`com.homeops.homeops`).
3. Install on your own iPhone: connect it, select it in Xcode and press Run.
   A free Apple ID works, but the app then expires after 7 days. With a paid
   Apple Developer Program membership it lasts a year and
   `flutter build ipa --export-method ad-hoc` (or `development`) produces an
   installable IPA for registered devices.
4. For TestFlight or the App Store use `flutter build ipa` and upload with
   Xcode or Transporter; App Store Connect asks export-compliance questions
   because the app uses SSH encryption.

`ios/Runner/Info.plist` already contains the local-network permission text
and enables the Files app access to downloaded files. mDNS discovery is
disabled on iOS because Apple requires a multicast networking entitlement for
it; Tailscale API discovery, the LAN scan and all SSH features work without it.

## HomeOps Web (1.7)

```
powershell -File scripts\build_web_core.ps1
```

builds the app for browsers (`flutter build web --release
--no-web-resources-cdn`, so CanvasKit comes from the site itself) and
cross-compiles the core for a Linux x86_64 server (`dart compile exe
--target-os linux --target-arch x64 lib/web_core/main.dart`). Results in
`build\web_core\`: `homeops-web-core`, `homeops-web-site.tar.gz` and
`SHA256SUMS.txt`. Neither holds a setting or a secret; the app writes the
settings to `~/.homeops-web/config.json` on the server (Settings →
Accounts → HomeOps Web → Connect).

On the server (as the SSH user, in `~/.homeops-web`, folder mode 700): the
core in `bin/`, the unpacked site in `site/`, and one container that keeps
it running, also after a reboot:

```
docker run -d --name homeops-web --restart unless-stopped --network host \
  --user "$(id -u):$(id -g)" --read-only --cap-drop ALL --security-opt no-new-privileges \
  -v "$HOME/.homeops-web:/data:ro" --entrypoint /data/bin/homeops-web-core \
  gcr.io/distroless/base-debian12 --config /data/config.json --site /data/site --host 127.0.0.1 --port 47900
```

The core listens on 127.0.0.1 only. Share it in the tailnet with
`sudo tailscale serve --bg 47900` (never Funnel). When installing or
updating, start the core first with an empty `site/` and check that an
anonymous `curl -i http://127.0.0.1:47900/main.dart.js` answers 401 with
`WWW-Authenticate: Session realm="HomeOps Web"`; only then copy the site.
An update keeps the same order: the new `bin/homeops-web-core` with an
empty `site/`, `docker restart homeops-web`, the anonymous check, then the
new site; since 1.8 the app does this (below).

## Releases and in-app updates (1.8)

```
powershell -File scripts\make_release.ps1 -SigningKey <release key file>
```

(or with the `HOMEOPS_RELEASE_KEY` variable set to that file) gathers the
packages, the two iPhone IPAs and the two HomeOps Web files in `releases\`,
writes `SHA256SUMS.txt` and signs it: `SHA256SUMS.txt.sig` is the base64
Ed25519 signature of that file, made by `tool/release_key.dart`. Without
the key, or when signing fails, the script stops: such a release must not
be published.

The app (Settings → About → Updates, and once a day if that switch is on)
asks GitHub for the newest release of Rocklerx/HomeOps and downloads only
from github.com. It keeps a downloaded file only when `SHA256SUMS.txt.sig`
checks out with a public key built into the app
(`lib/services/update/release_keys.dart`) and the file's SHA-256 is in that
list; anything else is deleted. Then:

- Android hands the APK to the system installer (the user confirms;
  Android refuses an APK that is not signed like the installed app);
- Windows starts the Setup with `/SILENT /SUPPRESSMSGBOXES /NORESTART
  /update=1` once HomeOps has closed, and the Setup opens HomeOps again;
- the iPhone opens the release page (the IPA is installed with Sideloadly);
- HomeOps Web on the server is updated from the app over SSH with the core
  and the site of the same signed release, in the order above: the new
  core starts with an empty `site/`, an anonymous visit must get the
  gate's own refusal (401 with `WWW-Authenticate: Session realm="HomeOps
  Web"`, the start page a redirect to `/login`), only then the new site
  goes in and the visit is repeated. Whenever an answer is not the gate's,
  the script stops the container (`docker stop homeops-web`) and the app
  says STOP (`WebLinkService.updateScript`; lab test
  `test/integration/web_update_lab_test.dart`).

The release key:

- is made once with `dart run tool/release_key.dart new <file>` (it refuses
  an existing file and a path inside a code folder) and prints the public
  key for `release_keys.dart`;
- stays outside the repository: on the development PC in
  `%USERPROFILE%\homeops-signing\`, next to the Android keystore, with a
  copy kept somewhere safe. Without it no later release can be installed
  from inside the app (the apps would have to be updated by hand once, with
  a new key in them);
- `dart run tool/release_key.dart verify releases\SHA256SUMS.txt` checks a
  signature with the keys the app holds (prints `VERIFY_OK`).

To change the key, one release carries both public keys and is signed with
the old one; the next release can then be signed with the new one.

Build paths: the compilers keep some file paths inside the binaries (the
Dart plugin registrant's file name in the Dart code; source file names in
two Windows plugins, in the WIL headers of the build folder and in the
C++/WinRT headers). Built from a folder under the user profile, those
paths name the Windows user. The release's Windows and Android packages
are therefore built from a copy of the project outside the user folder
(`C:\hb`, access for this account only; the toolchain's
`prepare_hb_180.ps1`, `hb_android.bat`, `hb_windows.bat`, then
`remove_hb.ps1`), with `CL=/DWINRT_NO_SOURCE_LOCATION` so C++/WinRT keeps
no header paths (they only served its error details). A drive letter for
the user folder (`subst`) does not help: Gradle and Flutter resolve it back
to the real path; and Windows does not start programs from the USB drive.
Before publishing, the contents of every release file are scanned for the
user name and the other private values.
