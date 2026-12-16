# Kiwy Remote para Windows x64

Vista previa portátil. La ventana usa WPF y el visor usa WebView2 con el cliente web de Kiwy Remote. El anfitrión usa C++, Media Foundation, WASAPI y TailRTC. La conexión real entre dos PC y el audio en hardware Windows siguen pendientes de validación.

## Uso

1. Instala Tailscale y Microsoft Edge WebView2 Runtime. Descomprime la carpeta completa y abre **KiwyRemote.exe**.
2. Para controlar otra computadora, pega su nombre MagicDNS completo o enlace HTTPS, pulsa **Conectar** y completa el inicio de sesión del anfitrión. **Guardar enlace** conserva la dirección en tu perfil local. Al quitarla, cierra también la sesión desde el portal si deseas revocarla.
3. Para compartir Windows, comprueba nombre e IP de un único equipo en línea. Pulsa **Compartir y mostrar QR** y confirma. El usuario autorizado puede ver el escritorio, controlarlo, escuchar audio y transferir archivos. Debe contar con una identidad de usuario de Tailscale. Se requiere acceso permitido por la VPN, MagicDNS y certificados HTTPS.
4. Desde Android, escanea el QR de la ventana con Kiwy Remote. Desde la Mac abre el anfitrión Windows en el visor o usa la dirección en el navegador. La dirección por sí sola no concede acceso.
5. Pulsa **Dejar de compartir** o cierra la ventana para terminar. La autorización, las sesiones y la estrella del anfitrión Windows duran como máximo hasta que dejes de compartir. Al volver a compartir debes autorizar de nuevo. Solo hay una sesión de inicio de sesión vigente por vez para el dispositivo elegido.

El proceso auxiliar KiwyHost se inicia al compartir. Usa Tailscale Serve en HTTPS 7443 hacia el puerto de bucle local 17581. El mapeo de Serve puede permanecer después de salir. No reutilices ese puerto local para otra app mientras esté configurado. No se instala un servicio de inicio automático. Ctrl + Alt + Supr, el escritorio seguro y el desbloqueo remoto no forman parte del paquete portátil.

## Compilación desde el código

Usa Windows x64 con Visual Studio 2022 Build Tools para C++, un Windows SDK reciente, CMake 3.24+, .NET SDK 10 y PowerShell 7. Ejecuta desde la raíz

```powershell
./windows/build-kiwy.ps1
```

El paquete queda en `dist/KiwyRemote-Windows-x64`. Para distribuirlo conserva las licencias y ofrece el código fuente correspondiente. Los archivos de la vista previa no llevan firma comercial. El flujo **Kiwy Remote Windows** ejecuta la compilación, las comprobaciones de direcciones y autorización, y la apertura de la ventana en Windows. No valida una sesión remota real.

Los scripts `windows/build.ps1` y `windows/release.ps1` pertenecen a la implementación original de TailRemote. Usa exclusivamente `build-kiwy.ps1` para esta variante.
