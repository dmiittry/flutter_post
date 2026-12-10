@echo off
rem Build installer and publish update. Usage: release.cmd [-SkipTests] [-NoUpload] [-Force]
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tool\release.ps1" %*
exit /b %ERRORLEVEL%
