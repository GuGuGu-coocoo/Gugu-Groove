@echo off
setlocal
cd /d "%~dp0.."
if not exist "bin\guitar-audio-engine.exe" exit /b 1
if not exist "build\polyphonic-witness\gg-polyphonic-witness.exe" exit /b 1
if not exist "build\windows-prepare" mkdir "build\windows-prepare"
>"build\windows-prepare\use-1211.flag" echo 1.2.11
if errorlevel 1 exit /b 1
echo Gugu Groove will use 1.2.11 on next launch.
