@echo off
rem 只让 Antigravity 这一个进程树走代理，不动系统代理、不影响其它软件
setlocal
set HTTPS_PROXY=http://127.0.0.1:7897
set HTTP_PROXY=http://127.0.0.1:7897
set NO_PROXY=127.0.0.1,localhost
start "" "%LOCALAPPDATA%\Programs\antigravity\Antigravity.exe" --proxy-server="http://127.0.0.1:7897"
endlocal
