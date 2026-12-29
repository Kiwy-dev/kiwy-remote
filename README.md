# Kiwy Remote

**Asistencia sin VPN** conecta dos equipos mediante una invitación temporal y un [servidor HTTPS de vinculación](pairing/README.md). Elige entre solo imagen o control autorizado. La ruta privada con Tailscale conserva audio, portapapeles, archivos y acceso RDP compatible. Esta vista previa se compila desde la rama de desarrollo.

**Versión en desarrollo.** Kiwy Remote deriva de [TailRemote 2.1.0](https://github.com/LewisOrton/tailremote/tree/4c511b389190096b0a943c106c6f22b931cf3366). Las compilaciones de TailRemote corresponden al proyecto original.

| Plataforma | Uso | Guía |
|---|---|---|
| macOS Apple Silicon | Anfitrión y visor integrados en Kiwy Remote | [Compilar en Mac](#macos) |
| Android ARM64 | Visor nativo y anfitrión de asistencia con gestos opcionales | [Instalación y gestos](android/README.md) |
| Windows x64 | Visor y anfitrión con equipos de confianza, QR e inicio opcional | [Compilar y probar](windows/README.md) |
| Navegador | Visor para Safari, Edge y Chrome | Abre el enlace privado del anfitrión |

## Windows x64

En [Releases](https://github.com/Kiwy-dev/kiwy-remote/releases) elige **KiwyRemote-Setup-x64.exe** para instalar en tu usuario. El ZIP completo incluye el mismo asistente como **Instalar.exe**, el acceso **Desinstalar.cmd** y una copia portátil en **Portatil**. Extrae el ZIP antes de abrirlo. Tailscale y Microsoft Edge WebView2 Runtime se instalan por separado.

Para quitar la aplicación usa **Configuración → Aplicaciones → Aplicaciones instaladas → Kiwy Remote**. Se conservan los favoritos locales y el perfil del visor. Se eliminan los permisos de entrada y el inicio automático. Cierra las sesiones y deja de compartir antes de quitarla. El paquete de prueba no tiene firma comercial.

## Windows bloqueado y transferencias

Desde Android 0.14 y Mac 0.5 elige **Entrar a Windows** para usar el cliente RDP integrado. Requiere que el equipo tenga una sesión iniciada, que Kiwy siga compartiendo y que el administrador haya habilitado Escritorio remoto de Windows con autenticación de nivel de red. Consulta la [configuración y límites](windows/README.md#pc-bloqueada). Usa **Conectar** para asistencia sin interrumpir la pantalla local. **Pasar datos** permite intercambiar archivos y texto.

## Primera conexión sin VPN

1. En el equipo que va a compartir, abre **Asistencia sin VPN** o **Compartir este Android**. Usa el servidor HTTPS de confianza y crea una invitación.
2. En el visor, abre la misma opción y elige unirte. Escanea el QR en Android o usa el enlace o el servidor y los 12 dígitos. Compara los seis dígitos por otro medio y confirma en ambos.
3. En el equipo que comparte, elige solo ver o permitir control. Selecciona la pantalla en el sistema. El permiso es temporal. Termina la sesión desde cualquier extremo.
4. En Mac, los permisos de pantalla y Accesibilidad se solicitan por separado desde **Permisos**. En **Archivos recibidos** puedes elegir una carpeta predeterminada o por dispositivo para tu red privada. Los archivos anteriores permanecen donde estaban.

## Primera conexión con Tailscale

1. Conecta ambos equipos a Tailscale. La cuenta identifica a quien se conecta y el anfitrión valida el equipo autorizado. MagicDNS y HTTPS permiten usar el enlace privado de Tailscale Serve. El QR incluye la dirección necesaria. La emisión de un certificado puede registrar el nombre DNS en los registros públicos de transparencia.
2. Abre el anfitrión y autoriza únicamente el dispositivo que va a entrar. Mantén la computadora despierta.
3. En Android, escanea el QR con **Agregar → Escanear QR**. En el visor Windows o en el navegador usa el enlace HTTPS. Comprueba el nombre del anfitrión antes de iniciar sesión.
4. Guarda el enlace si lo necesitas. Al terminar, revoca el acceso desde la computadora que compartiste.

## macOS

Usa las herramientas de desarrollo de Apple, Rust, Python 3 y CMake. Ejecuta desde la raíz del repositorio

```sh
./tailrtc/scripts/build_mbedtls_min.sh
./macos/build.sh
```

La compilación genera una aplicación en `macos/.build/Kiwy Remote.app`. Usa `./macos/install.sh` para instalarla y actualizarla. El instalador comprueba la firma antes de reemplazar la versión anterior, rechaza una firma temporal y evita interrumpir sesiones activas. Al pasar por primera vez de una firma temporal a una estable, macOS puede solicitar Grabación de pantalla, Accesibilidad y la aprobación del servicio de desbloqueo. Si aparece una entrada activada de la versión anterior, quítala en Ajustes y agrega la copia de Aplicaciones. Comprueba los permisos en **Compartir esta Mac**.

La firma privada opcional se realiza con rcodesign 0.29.0 para Apple Silicon, instalado en `~/.local/libexec/kiwy-remote/rcodesign`. El archivo `~/.credentials/kiwy-remote-signing.env` usa permisos 600 dentro de un directorio 700. Contiene la variable `KIWY_REMOTE_SIGNING_PEM_B64` con la clave privada PKCS#8 y el certificado de firma en PEM, codificados juntos en base64. Mantén la misma identidad para cada actualización y protege el archivo como una contraseña. La firma local solo sirve para uso privado. Para distribuir a terceros utiliza Developer ID y notarización. Nunca incluyas la clave privada en un paquete, informe o repositorio.

- **Mis equipos** → elige una computadora → **Conectar**. El otro equipo debe autorizar a esta Mac. Si necesitas escribir una dirección, pulsa **Usar enlace**. Las estrellas colocan tus favoritos al principio.
- **Compartir esta Mac** → revisa los permisos → **Vincular dispositivo**. Autoriza el equipo y escanea el QR o copia el enlace. Una vez vinculado, conecta desde el otro equipo.
- **Ajustes** (⌘,) reúne desbloqueo remoto, inicio automático, cuenta, sesiones y opciones de red. Consulta [Desbloquear la Mac desde Android](android/README.md#desbloquear-la-mac-desde-android).
- **⌘W** cierra la ventana y mantiene el anfitrión en la barra de menús. **⌘Q** cierra Kiwy Remote y termina el servicio de escritorio remoto.

### Comprobar el desbloqueo sin bloquear la Mac

En **Kiwy Remote → Ajustes**, activa **Desbloqueo remoto**. Desde la versión 0.4.3 la app incluye un componente independiente llamado `dev.kiwy.remote.input`. macOS puede pedirte que lo autorices en segundo plano aunque ya hubieras aprobado la versión anterior. Si aparece **Pendiente de aprobación en macOS**, pulsa **Abrir Ajustes** y autoriza el componente de Kiwy Remote.

**Servicio de desbloqueo listo** indica que el servicio arrancó y aceptó la conexión local de la app firmada. Esta comprobación no envía pulsaciones ni bloquea la pantalla. Si el servicio tiene permiso pero no responde, espera a que aparezca la confirmación antes de probarlo desde el teléfono.

## Proyecto

Consulta [cómo contribuir](CONTRIBUTING.md), [seguridad](SECURITY.md), [licencia AGPL-3.0](LICENSE) y [avisos de terceros](THIRD_PARTY_LICENSES.md). Se conservan nombres internos, atribuciones y componentes de TailRemote para mantener la compatibilidad del protocolo. El primer historial de Kiwy Remote parte de una instantánea del código modificado en diciembre de 2026.
