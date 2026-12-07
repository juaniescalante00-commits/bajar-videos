@echo off
cd /d "%~dp0"
echo Buscando novedades...
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ProgressPreference='SilentlyContinue'; foreach($f in 'servidor.ps1','index.html'){ try { Invoke-WebRequest ('https://raw.githubusercontent.com/juaniescalante00-commits/bajar-videos/main/'+$f) -OutFile ($f+'.nuevo') -UseBasicParsing -TimeoutSec 20; if((Get-Item ($f+'.nuevo')).Length -gt 2000){ Move-Item ($f+'.nuevo') $f -Force } } catch {} }"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0servidor.ps1"
pause
