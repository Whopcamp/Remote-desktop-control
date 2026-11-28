@echo off
setlocal
cd /d "%~dp0"
if not exist "credentials.json" (
  echo No credentials.json yet. Run the bootstrap first.
  exit /b 0
)
powershell -NoProfile -Command ^
  "$c = Get-Content 'credentials.json' -Raw | ConvertFrom-Json; Write-Host ''; Write-Host '  REMOTE DESKTOP CREDENTIALS'; Write-Host '  ---------------------------'; if ($c.tools.liteManager) { Write-Host ('  LiteManager ID : ' + $c.tools.liteManager.id) }; if ($c.tools.anyDesk) { Write-Host ('  AnyDesk ID     : ' + $c.tools.anyDesk.id) }; Write-Host ('  Password       : ' + $c.password); Write-Host ''"
endlocal
