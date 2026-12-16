# Kiwy Remote

Escritorio remoto sobre Tailscale. Abre una computadora desde tu teléfono o desde otra computadora, con video, audio del sistema, control de mouse y teclado, transferencia de archivos y portapapeles manual.

**Versión en desarrollo.** Kiwy Remote deriva de [TailRemote 2.1.0](https://github.com/LewisOrton/tailremote/tree/4c511b389190096b0a943c106c6f22b931cf3366). Las compilaciones de TailRemote corresponden al proyecto original.

| Plataforma | Uso | Guía |
|---|---|---|
| macOS Apple Silicon | Anfitrión y visor en aplicaciones separadas | [Compilar en Mac](#macos) |
| Android ARM64 | Visor nativo con gestos, audio, QR y tres cursores animados | [Instalación y gestos](android/README.md) |
| Windows x64 | Visor y anfitrión con equipos de confianza, QR e inicio opcional | [Compilar y probar](windows/README.md) |
| Navegador | Visor para Safari, Edge y Chrome | Abre el enlace privado del anfitrión |

## Windows x64

En [Releases](https://github.com/Kiwy-dev/kiwy-remote/releases) elige **KiwyRemote-Setup-x64.exe** para instalar en tu usuario. El ZIP completo incluye el mismo asistente como **Instalar.exe**, el acceso **Desinstalar.cmd** y una copia portátil en **Portatil**. Extrae el ZIP antes de abrirlo. Tailscale y Microsoft Edge WebView2 Runtime se instalan por separado.

Para quitar la aplicación usa **Configuración → Aplicaciones → Aplicaciones instaladas → Kiwy Remote**. Se conservan los favoritos locales y el perfil del visor. Se eliminan los permisos de entrada y el inicio automático. Cierra las sesiones y deja de compartir antes de quitarla. El paquete de prueba no tiene firma comercial.

## Primera conexión

1. Conecta ambos equipos a Tailscale. Configura MagicDNS y HTTPS. La emisión de un certificado puede registrar el nombre DNS en los registros públicos de transparencia.
2. Abre el anfitrión y autoriza únicamente el dispositivo que va a entrar. Mantén la computadora despierta.
3. En Android, escanea el QR con **Agregar → Escanear QR**. En el visor Windows o en el navegador usa el enlace HTTPS. Comprueba el nombre del anfitrión antes de iniciar sesión.
4. Guarda el enlace si lo necesitas. Al terminar, revoca el acceso desde la computadora que compartiste.

## macOS

Usa las herramientas de desarrollo de Apple y CMake. Ejecuta desde la raíz del repositorio

```sh
./tailrtc/scripts/build_mbedtls_min.sh
SIGN_IDENTITY=- ./macos/build.sh
./macos/Viewer/build.sh
```

El anfitrión queda en `macos/.build/Kiwy Remote.app` y el visor en `macos/dist/Kiwy Remote Visor.app`. Autoriza Grabación de pantalla y Accesibilidad solo para la copia que vayas a usar. Una nueva firma local puede requerir volver a conceder permisos. En el visor abre **Dispositivos vinculados → Vincular dispositivo**. La Mac admite equipos de la misma cuenta autorizados individualmente.

## Proyecto

Consulta [cómo contribuir](CONTRIBUTING.md), [seguridad](SECURITY.md), [licencia AGPL-3.0](LICENSE) y [avisos de terceros](THIRD_PARTY_LICENSES.md). Se conservan nombres internos, atribuciones y componentes de TailRemote para mantener la compatibilidad del protocolo. El primer historial de Kiwy Remote parte de una instantánea del código modificado en diciembre de 2026.
