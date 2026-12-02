@echo off
setlocal
cd /d "%~dp0"

where flutter >nul 2>nul
if errorlevel 1 (
  echo Flutter was not found. Add the Flutter bin folder to PATH and try again.
  pause
  exit /b 1
)

echo Building the release APK...
call flutter build apk --release
set "BUILD_EXIT_CODE=%ERRORLEVEL%"

if not "%BUILD_EXIT_CODE%"=="0" (
  echo.
  echo APK build failed. Review the error messages above.
) else (
  echo.
  echo APK build successful:
  echo %~dp0build\app\outputs\flutter-apk\app-release.apk
)

echo.
pause
exit /b %BUILD_EXIT_CODE%
