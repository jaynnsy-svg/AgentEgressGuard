@echo off
rem 通用单程序代理启动器模板：仅让目标进程树走本地代理端口，不修改 Windows 系统代理、不影响其它软件
setlocal
set "PROXY_PORT=7897"
set "TARGET_EXE=%~1"

if "%TARGET_EXE%"=="" (
  echo 用法: %~nx0 "C:\Path\To\YourApp.exe" [额外启动参数]
  exit /b 1
)

set "HTTPS_PROXY=http://127.0.0.1:%PROXY_PORT%"
set "HTTP_PROXY=http://127.0.0.1:%PROXY_PORT%"
set "NO_PROXY=127.0.0.1,localhost"

start "" "%TARGET_EXE%" --proxy-server="http://127.0.0.1:%PROXY_PORT%" %2 %3 %4 %5
endlocal
