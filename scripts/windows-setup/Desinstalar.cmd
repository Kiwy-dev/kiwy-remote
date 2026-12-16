@echo off
setlocal
set "folder=%LOCALAPPDATA%\Programs\Kiwy Remote"
if exist "%folder%\unins000.exe" (
    start "" "%folder%\unins000.exe"
    exit /b 0
)
echo No se encontro una instalacion de Kiwy Remote para este usuario.
echo Revisa Configuracion ^> Aplicaciones ^> Aplicaciones instaladas.
echo Si usaste la version portatil, cierra Kiwy Remote y elimina su carpeta.
pause
exit /b 1
