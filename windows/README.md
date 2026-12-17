# Kiwy Remote para Windows x64 · 0.6.0

En [Releases](https://github.com/Kiwy-dev/kiwy-remote/releases) descarga **KiwyRemote-Setup-x64.exe** y cierra la versión anterior. El instalador funciona por usuario. La alternativa portátil está dentro del ZIP. Instala Tailscale y Microsoft Edge WebView2 Runtime. Para compartir, habilita MagicDNS y HTTPS en tu red de Tailscale.

## Conectar dos equipos

1. En la PC que vas a controlar abre **Compartir esta PC**. Confirma el nombre y la IP de la Mac o del teléfono. Si es tu dispositivo de confianza marca **Recordar este dispositivo durante 30 días**. Pulsa **Autorizar y mostrar QR**. Puedes agregar hasta 16 dispositivos. Cada cambio corta las conexiones en curso.
2. En Android escanea el QR. En otra computadora pega la dirección privada y guárdala en **Mis equipos**. Inicia sesión con la identidad que Tailscale acredita en ese dispositivo. El permiso permite control, audio y transferencia de archivos. El enlace solo identifica al anfitrión.
3. Para conservar la sesión, elige recordarla en ambos extremos. El anfitrión guarda una sesión por dispositivo y los favoritos mediante DPAPI del usuario de Windows. La fecha de autorización limita incluso las sesiones recordadas. Una sesión temporal dura hasta 8 horas y la autorización de una sola vez termina al dejar de compartir o a las 24 horas.
4. Minimiza la ventana para seguir compartiendo. Al cerrar, el proceso auxiliar se detiene. En **Ajustes**, la copia instalada permite iniciar la app minimizada al entrar en Windows y compartir con los equipos recordados. Esta opción requiere confirmación y viene desactivada. Para reanudar manualmente pulsa **Compartir con autorizados**.
5. **Dejar de compartir** termina la transmisión, descarta permisos temporales y desactiva el inicio automático. **Cerrar sesiones** invalida los inicios recordados. **Retirar acceso** elimina el permiso del dispositivo seleccionado. Tailscale Serve puede conservar la ruta privada del puerto 7443 hacia 127.0.0.1:17581. Reserva ese puerto para Kiwy.

## PC bloqueada

Kiwy usa la sesión interactiva para compartir. Para entrar a una PC bloqueada usa el [Escritorio remoto de Microsoft](https://learn.microsoft.com/windows-server/remote/remote-desktop-services/remotepc/remote-desktop-allow-access). En Windows Pro, Enterprise o Education revisa **Ajustes → Abrir ajustes de Escritorio remoto** con el administrador. Mantén la autenticación de nivel de red y limita el acceso en el firewall y en Tailscale a las máquinas autorizadas. Evita publicar el puerto en Internet. Windows Home solo puede actuar como cliente de este modo.

- Desde Windows selecciona la dirección en **Mis equipos → Entrar a Windows bloqueado**. En el cliente de Microsoft pulsa **Ctrl + Alt + Fin** para la pantalla de seguridad.
- En macOS 0.5 y Android 0.14 abre la ficha de la PC después de iniciar sesión en Kiwy y pulsa **Entrar a Windows**. Compara el código de 12 caracteres con **Kiwy Remote → Ajustes** en esa PC por un medio de confianza. Cancela si difiere. Usa una cuenta local autorizada para Escritorio remoto y su contraseña de Windows. El PIN de Windows Hello no sirve para este modo.
- El cliente nativo usa IronRDP con NLA y verifica la huella SHA-256 completa del certificado de Windows obtenido desde Kiwy por HTTPS. La primera prueba requiere una sola identidad vigente en el almacén Remote Desktop de la PC, el puerto predeterminado y una dirección IPv4 de Tailscale. Si cambia el certificado vuelve a compartir desde Windows. Mantén Kiwy abierto y compartiendo en la cuenta de destino, la sesión de usuario iniciada, la PC despierta y Tailscale conectado. Esta versión no ofrece acceso tras un reinicio antes del primer inicio de sesión ni acceso mediante puerta de enlace o autenticación de dominio externa.
- Microsoft valida la cuenta de Windows por separado y puede desconectar al usuario local. Revocar un permiso en Kiwy solo afecta a Kiwy. La aplicación no habilita RDP ni cambia el firewall o las políticas del sistema.

## Pasar datos

Desde la pestaña de Android o la barra del visor de Mac abre **Pasar datos**. Puedes enviar varios archivos o una carpeta comprimida en ZIP a Descargas. Para bajar archivos, copia un archivo local en el Explorador o Finder y elige recibir en el visor. Solo se ofrece el primer archivo regular no vacío. Si son varios, comprímelos antes de copiarlos. Los documentos, fotos, videos, instaladores y ZIP se transfieren como archivos. El portapapeles manual admite texto y enlaces. En una sesión de Windows las transferencias requieren que Kiwy siga compartiendo en la misma cuenta. Para audio y asistencia compartida usa **Conectar**.

## Instalación y desarrollo

Para desinstalar usa **Configuración → Aplicaciones → Aplicaciones instaladas → Kiwy Remote**. Se eliminan el inicio automático, los permisos y las sesiones del anfitrión. Se conservan los enlaces y el perfil del visor. Cierra las sesiones del visor antes de desinstalar.

Compila en Windows x64 con Visual Studio 2022 Build Tools para C++, Windows SDK, CMake 3.24+, .NET SDK 10 y PowerShell 7. Ejecuta `./windows/build-kiwy.ps1` desde la raíz. El resultado queda en `dist/KiwyRemote-Windows-x64`. Los scripts build.ps1 y release.ps1 de windows corresponden a TailRemote. Consulta el flujo Kiwy Windows installer para empaquetar mediante Inno Setup. Conserva las licencias y el código correspondiente al distribuir.

El instalador preliminar carece de firma comercial. Las pruebas automatizadas no cubren una sesión completa de escritorio ni la reproducción de audio entre equipos físicos.
