@ECHO OFF
REM Build the split-per-ABI release APKs and open the output folder.
REM Same job as utils/build-droid.sh (this one is for cmd.exe / double-click).
REM This file is deliberately pure ASCII: cmd.exe decodes batch text with the
REM console code page, so Chinese here is either mojibake (saved as UTF-8) or
REM gets corrupted by editors (saved as GBK). Chinese messages live in the .sh.

PUSHD %~dp0\..
IF EXIST "pubspec.yaml" GOTO CheckFlutter
ECHO Not a Flutter project root (no pubspec.yaml) in: %CD%
POPD
EXIT /B 1

:CheckFlutter
WHERE flutter >NUL 2>NUL
IF ERRORLEVEL 1 GOTO NoFlutter
GOTO Build

:NoFlutter
ECHO flutter was not found on PATH (install the Flutter SDK or add its bin folder).
POPD
EXIT /B 1

:Build
REM `call` is required: flutter is a .bat, and invoking it without call would
REM transfer control away and never come back (the exit-code check below would
REM never run).
call flutter build apk --release --split-per-abi
IF ERRORLEVEL 1 GOTO Failed
START build\app\outputs\flutter-apk\
POPD
EXIT /B 0

:Failed
ECHO Build failed. flutter exited with code %ERRORLEVEL%.
POPD
EXIT /B %ERRORLEVEL%
