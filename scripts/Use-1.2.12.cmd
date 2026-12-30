@echo off
setlocal
cd /d "%~dp0.."
if not exist "bin\guitar-audio-integrated.exe" exit /b 1
if exist "build\windows-prepare\use-1211.flag" del "build\windows-prepare\use-1211.flag"
if exist "build\windows-prepare\use-1211.flag" exit /b 1
echo Gugu Groove will use 1.2.12 on next launch.
