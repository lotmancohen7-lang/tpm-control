@echo off
rem TPM Control launcher - double-click to start. Asks for administrator rights.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\TpmControl.ps1"
