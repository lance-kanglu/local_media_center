@ECHO OFF
PUSHD %~dp0\..
IF EXIST "pubspec.yaml" GOTO Build
EXIT /B 1

:Build
flutter build apk --release --split-per-abi && START build\app\outputs\flutter-apk\
