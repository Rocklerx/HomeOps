@echo off
rem ---------------------------------------------------------------------------
rem Builds the HomeOps Windows release (x64) without a Visual Studio install.
rem
rem Uses the portable MSVC 14.44 + Windows SDK 26100 toolchain, CMake and Ninja
rem from %HOMEOPS_TC%. Flutter only supports the Visual Studio CMake generator,
rem so this script lets "flutter build windows" generate its ephemeral files and
rem then configures and builds the same CMake project with Ninja.
rem
rem On a machine with Visual Studio 2022 ("Desktop development with C++"),
rem plain "flutter build windows --release" works instead.
rem ---------------------------------------------------------------------------
setlocal EnableExtensions
call "%USERPROFILE%\homeops-toolchain\env.bat"
call "%HOMEOPS_TC%\msvc-portable\msvc\setup_x64.bat"
rem vswhere stand-in so Flutter's native-assets step finds the portable compiler.
set "ProgramFiles(x86)=%HOMEOPS_TC%\fakepf86"
set "PROJ=%~dp0.."
cd /d "%PROJ%"

rem Google sign-in client for the Drive sync (made by scripts\google_defines.ps1;
rem kept outside the project). Without it the build has no Google sync.
set "DEFINES="
set "GDEF=%USERPROFILE%\homeops-signing\google-defines.json"
if exist "%GDEF%" set "DEFINES=--dart-define-from-file=%GDEF%"
if not defined DEFINES echo WARNING: %GDEF% not found - building without Google sync.

echo [%TIME%] Generating Flutter ephemeral build files...
call flutter build windows --release --no-pub %DEFINES% > "%HOMEOPS_TC%\logs\flutter-build-windows-gen.log" 2>&1
rem The step above is expected to stop at the Visual Studio generator.
if not exist "windows\flutter\ephemeral\generated_config.cmake" (
  echo ERROR: Flutter did not generate windows\flutter\ephemeral\generated_config.cmake
  type "%HOMEOPS_TC%\logs\flutter-build-windows-gen.log"
  exit /b 1
)

rem The step above empties windows\flutter\ephemeral, but flutter assemble's
rem cached "unpack_windows" step does not notice that the engine files
rem (flutter_windows.dll, .lib, headers) are gone. Drop that stamp so they are
rem copied again.
for /d %%D in (".dart_tool\flutter_build\*") do (
  if exist "%%~D\unpack_windows.stamp" del /q "%%~D\unpack_windows.stamp"
)

set "BUILD_DIR=build\windows\ninja-x64"
echo [%TIME%] Configuring CMake (Ninja, Release)...
cmake -S windows -B "%BUILD_DIR%" -G Ninja -DCMAKE_BUILD_TYPE=Release -DFLUTTER_TARGET_PLATFORM=windows-x64 ^
  -DCMAKE_C_COMPILER=cl -DCMAKE_CXX_COMPILER=cl || exit /b 1

echo [%TIME%] Running flutter assemble (Dart AOT, assets, engine files)...
rem Ninja needs flutter_windows.dll.lib to exist before it plans the link
rem steps; the Visual Studio generator only orders targets, so build it first.
cmake --build "%BUILD_DIR%" --target flutter_assemble || exit /b 1

echo [%TIME%] Building and installing...
cmake --build "%BUILD_DIR%" --target install || exit /b 1

rem App-local Visual C++ runtime so the app runs without the VC++ redistributable.
set "CRT=%HOMEOPS_TC%\msvc-portable\msvc\VC\Tools\MSVC\%VCToolsVersion%\bin\Hostx64\x64"
for %%F in (msvcp140.dll vcruntime140.dll vcruntime140_1.dll) do (
  if exist "%CRT%\%%F" copy /y "%CRT%\%%F" "%BUILD_DIR%\runner\" > nul
)
echo [%TIME%] WINDOWS_BUILD_OK %BUILD_DIR%\runner\HomeOps.exe
endlocal
