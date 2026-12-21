@echo off
setlocal
cd /d "%~dp0"
dotnet --version || goto fail
dotnet publish FlowVoice.csproj -c Release -r win-x64 --self-contained true -o "%LOCALAPPDATA%\FlowVoicePreview" || goto fail
start "" /wait "%LOCALAPPDATA%\FlowVoicePreview\FlowVoice.exe" --check
if errorlevel 1 goto fail
start "" "%LOCALAPPDATA%\FlowVoicePreview\FlowVoice.exe"
exit /b 0
:fail
echo Check that the .NET 10 SDK is installed and that FlowVoice is closed.
pause
exit /b 1
