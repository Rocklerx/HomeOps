@echo off
rem ---------------------------------------------------------------------------
rem Builds the signed HomeOps Android release APK: one universal APK for ARM
rem devices (arm64-v8a + armeabi-v7a). Fire tablets, OnePlus and Redmi phones
rem are all ARM; the x86_64 part (Intel Android devices, emulators) is left
rem out to keep the download small (about 47 MB instead of 72 MB).
rem
rem   scripts\build_android.bat            release APK (ARM)
rem   scripts\build_android.bat x64test    x86_64-only APK for the emulator,
rem                                        saved as homeops-x64-emulator-test.apk
rem                                        (never released)
rem
rem Build the x64 test APK first and the release APK last: both use the same
rem output file name, and scripts\make_release.ps1 refuses an APK that
rem contains x86_64 code.
rem
rem Signing: android\key.properties must point at the release keystore
rem (see docs\BUILDING.md). Without it the APK is signed with the debug key.
rem ---------------------------------------------------------------------------
setlocal EnableExtensions
call "%USERPROFILE%\homeops-toolchain\env.bat"
set "PROJ=%~dp0.."
cd /d "%PROJ%"
set "OUT=build\app\outputs\flutter-apk"
rem Google sign-in client for the Drive sync (made by scripts\google_defines.ps1;
rem kept outside the project). Without it the build has no Google sync.
set "DEFINES="
set "GDEF=%USERPROFILE%\homeops-signing\google-defines.json"
if exist "%GDEF%" set "DEFINES=--dart-define-from-file=%GDEF%"
if not defined DEFINES echo WARNING: %GDEF% not found - building without Google sync.
rem (No parenthesised blocks: %ERRORLEVEL% inside them is read too early.)
if /i "%~1"=="x64test" goto :x64
echo [%DATE% %TIME%] flutter build apk --release --target-platform android-arm,android-arm64
call flutter build apk --release --no-pub --target-platform android-arm,android-arm64 %DEFINES%
set "RC=%ERRORLEVEL%"
goto :done
:x64
echo [%DATE% %TIME%] flutter build apk --release --target-platform android-x64
call flutter build apk --release --no-pub --target-platform android-x64 %DEFINES%
set "RC=%ERRORLEVEL%"
if "%RC%"=="0" copy /y "%OUT%\app-release.apk" "%OUT%\homeops-x64-emulator-test.apk" >nul
:done
echo [%DATE% %TIME%] APK_EXIT=%RC%
if not "%RC%"=="0" exit /b %RC%
dir "%OUT%\*.apk"
endlocal
