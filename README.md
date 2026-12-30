# Kiwy Remote

**Directo** permite intercambiar archivos o compartir pantalla con permiso, sin VPS, cuenta ni Tailscale. La invitación y la respuesta viajan por QR o texto. Entre redes diferentes, ambas aplicaciones intentan abrir una ruta directa. Si no es posible, la sesión falla sin pasar a un retransmisor. Es una vista previa de desarrollo.

| Modo | Cómo se vincula | Qué permite |
|---|---|---|
| [Por código](pairing/QUICK.md) | Mismo servicio de vinculación HTTPS y número permanente del equipo | Llamada con aceptación, guardados, alias y conexión directa |
| [Directo](pairing/DIRECT.md) | Dos QR o textos largos, con STUN opcional | Archivos en ambos sentidos, vista y control temporal autorizado |
| [Asistencia con servidor](pairing/README.md) | Servicio HTTPS de confianza, QR o 12 dígitos | Vista y control temporal autorizado, TURN opcional |
| Red privada | Tailscale y autorización del dispositivo | Incluye también audio, portapapeles y RDP donde se admitan |

**Versión en desarrollo.** Kiwy Remote deriva de [TailRemote 2.1.0](https://github.com/LewisOrton/tailremote/tree/4c511b389190096b0a943c106c6f22b931cf3366). Las compilaciones de TailRemote corresponden al proyecto original.

| Plataforma | Uso | Guía |
|---|---|---|
| macOS Apple Silicon | Anfitrión y visor integrados en Kiwy Remote | [Compilar en Mac](#macos) |
| Android ARM64 | Visor nativo y anfitrión de asistencia con gestos opcionales | [Instalación y gestos](android/README.md) |
| Windows x64 | Visor y anfitrión con equipos de confianza, QR e inicio opcional | [Compilar y probar](windows/README.md) |
| Navegador | Visor para Safari, Edge y Chrome | Abre el enlace privado del anfitrión |

## Actualizaciones desde GitHub

Los paquetes preliminares se publican por plataforma en [Releases de Kiwy Remote](https://github.com/Kiwy-dev/kiwy-remote/releases). Comprueba el nombre del archivo y su SHA-256. Los paquetes de esta etapa son para pruebas.

- **Android ARM64**. Abre **☰ → Ajustes → Buscar actualizaciones** (en 0.20.1, **Configuración**). La APK principal `Kiwy-Remote-Android-arm64.apk` actualiza la app original y se instala por separado de **Kiwy Remote Prueba**. [Cómo mantener los datos de cada edición](android/README.md).
- **macOS Apple Silicon**. En 0.8.2 o posterior, abre **Kiwy Remote → Buscar actualizaciones…**. El aviso enlaza a la publicación de `KiwyRemote-macOS-arm64.dmg`. La instalación es manual. La versión preliminar tiene firma local y carece de notarización de Apple.
- **Windows x64**. En la aplicación completa, usa **Ajustes** para revisar el estado. El cliente verifica `KiwyRemote-Setup-x64.exe` y pide confirmación antes de abrir el instalador.

## Windows x64

En [Releases](https://github.com/Kiwy-dev/kiwy-remote/releases) elige **KiwyRemote-Setup-x64.exe** para instalar en tu usuario. El ZIP completo incluye el mismo asistente como **Instalar.exe**, el acceso **Desinstalar.cmd** y una copia portátil en **Portatil**. Extrae el ZIP antes de abrirlo. Tailscale y Microsoft Edge WebView2 Runtime se instalan por separado.

Para quitar la aplicación usa **Configuración → Aplicaciones → Aplicaciones instaladas → Kiwy Remote**. Se conservan los favoritos locales y el perfil del visor. Se eliminan los permisos de entrada y el inicio automático. Cierra las sesiones y deja de compartir antes de quitarla. El paquete de prueba no tiene firma comercial.

## Windows bloqueado y transferencias

Desde Android 0.14 y Mac 0.5 elige **Entrar a Windows** para usar el cliente RDP integrado. Requiere que el equipo tenga una sesión iniciada, que Kiwy siga compartiendo y que el administrador haya habilitado Escritorio remoto de Windows con autenticación de nivel de red. Consulta la [configuración y límites](windows/README.md#pc-bloqueada). Usa **Conectar** para asistencia sin interrumpir la pantalla local. **Pasar datos** permite intercambiar archivos y texto.

## Por código y equipos guardados

**ID fijo y soporte temporal**. Cada equipo conserva su ID por servidor. Para recibir asistencia de alguien ajeno, abre **Inicio → Código temporal** en Mac o Windows, o **Crear ID temporal** en Android. En Android detén primero la recepción en segundo plano si está activa. El ID temporal se genera en memoria y sirve durante 10 minutos para iniciar una conexión. Verifica la solicitud antes de aceptar. Al terminar, el ID fijo permanece oculto hasta que decidas mostrarlo. La persona que te ayuda puede ver el ID temporal en sus recientes, pero ese número deja de funcionar al terminar la sesión.

En la Mac puedes iniciar también una llamada desde el modo temporal. **Renovar** genera otro código temporal. **Mostrar ID** vuelve a mostrar el número habitual. Si el servidor marca **Código ocupado**, puedes usar un temporal para recibir asistencia mientras se libera el registro o usar **QR** para prescindir del servidor de códigos. **Ajustes → Restablecer conexión** reintenta con la misma identidad. Cambiar permanentemente el ID en **Servidor y privacidad** requiere volver a autorizar los accesos guardados.

1. A partir de Mac 0.8.3, Windows 0.8.2 y Android 0.20.2, abre **Inicio**. En Android 0.20.1, abre **Por código**. Comprueba que el código del receptor esté activo. En Mac 0.8.5 se activa al abrir Inicio con el servicio predeterminado, salvo que lo hayas pausado. Ambos equipos deben usar el mismo [servicio de Kiwy](pairing/QUICK.md). La opción predeterminada es `https://kiwy-remote-quick.kiwystudio.workers.dev`. En Mac puedes cambiarla en **Ajustes → Servidor y privacidad**. Para conectarte sin servidor, selecciona **Usar QR**.
2. Escribe una vez el número de 12 dígitos del otro equipo. Ahí verán la solicitud y podrán aceptarla o rechazarla. Confirma con la otra persona quién llama. El nombre lo elige cada usuario. Si no esperabas la llamada, recházala.
3. Una vez conectado, guarda el equipo con un alias. Para volver a contactar, selecciónalo en guardados. El receptor debe estar disponible. Guardar un equipo por sí solo conserva la confirmación manual.
4. Para omitir la confirmación en futuras llamadas de ese equipo, **en el receptor** activa **Aceptar conexiones automáticamente** en su ficha y confirma la identidad. Funciona mientras el receptor tenga su número activo. En Android 0.20.2 o posterior, abre **☰ → Equipos → ⋯ → Aceptar llamadas automáticamente**. En Mac abre **Equipos → ⋯ → Acceso de confianza** en la fila correspondiente. Desmarca la opción para volver a preguntar. Para cortar la llamada actual, elige terminar o cerrar la conexión. Esta opción por sí sola mantiene privada la pantalla. La autorización de archivos se conserva en cada envío.
5. La miniatura se guarda en este dispositivo solo cuando tú lo eliges mientras ves una pantalla autorizada. Evita capturar datos sensibles. Puedes olvidar el equipo, su alias y su miniatura. Un cambio de servidor o de identidad requiere volver a comprobar el equipo.

**Desde Android 0.20.4 a Mac 0.8.5**. Al recibir la primera llamada por código, verifica el número del teléfono en la Mac y pulsa **Permitir siempre pantalla y control**. Kiwy guarda ese equipo al verificar la sesión. Al volver a llamar desde el teléfono verás y controlarás la pantalla principal autorizada si la Mac está desbloqueada y tiene permisos de Grabación de pantalla y Accesibilidad. Elegir **Aceptar una vez** conserva la pantalla privada. La estrella por sí sola no concede permisos.

Durante la sesión usa **Cambiar vista…** para mostrar una ventana o una pantalla. Una ventana es de solo imagen. El control se reanuda al volver a la pantalla autorizada si el permiso sigue vigente. Elegir otro monitor o **Retirar control** lo retira hasta la próxima sesión. **Quitar acceso y desconectar** revoca también el acceso futuro. En **Equipos → ⋯ → Acceso de confianza** puedes desactivar la autorización sin iniciar sesión.

Para recibir llamadas con Kiwy minimizado, en Mac 0.8.4 o posterior abre **Ajustes → Recibir solicitudes en segundo plano**. En Windows 0.8.3 activa tu número y marca **Opciones de conexión → Recibir en segundo plano**. Déjalo abierto. Si la conexión se interrumpe, comprueba que el código siga activo.

**Android 0.20.5** permite elegir cómo recibir llamadas en [☰ → Ajustes](android/README.md#recibir-llamadas-y-elegir-en-quién-confiar).

- En **Equipos de confianza**, elige la Mac y activa **Aceptar llamadas automáticamente** y **Esperar a que desbloquee el teléfono**. Si bloqueas el teléfono con **Recibir conexiones** abierto y Android mantiene activa la app, Kiwy espera hasta 55 segundos para conectar al desbloquearlo.
- **Recibir solicitudes en segundo plano** requiere notificaciones. Toca **Revisar** y desbloquea el teléfono para abrir Kiwy, o pulsa **Rechazar**. El servicio termina con **Detener** o cuando Android lo cierra. Tras reiniciar, vuelve a activarlo.

Android pide permiso por separado para compartir la pantalla, controlar el teléfono y recibir archivos. Consulta la [guía para controlar Android desde una Mac](android/README.md#controlar-android-desde-una-mac).

La solicitud vence al minuto. En Android 0.20.5 la espera al bloquear el teléfono o recibir en segundo plano dura hasta 55 segundos. Una sesión verificada sigue abierta hasta que uno de los dos la termine o se pierda la conexión. Cierra la sesión antes de dejar el equipo sin supervisión. En cualquiera de los dos modos directos una red restrictiva puede impedir el enlace entre dispositivos.

## Conexión directa sin VPS

1. Abre **Directo** en ambos equipos. En redes distintas deja habilitado STUN. Si solo necesitas la red local puedes desactivarlo en ambos.
2. En A, el equipo cuya pantalla podrías compartir, crea una invitación. B la escanea o pega el código completo y genera una respuesta. Devuelve la respuesta a A y ábrela ahí. Puedes usar un chat privado de confianza. Mantén Kiwy abierto y devuelve el código cuanto antes. La invitación vence a los cinco minutos.
3. Compara los cinco grupos de cuatro caracteres en ambas pantallas, en persona o por llamada. Si los veinte caracteres coinciden, confirma en ambos equipos. Si difieren, termina la conexión y revisa con quién intercambiaste los códigos.
4. Para documentos, elige un archivo no vacío de hasta 300 GB (300 000 000 000 bytes) en cualquiera de los equipos actualizados. Al conectar con una versión anterior se conservan sus límites, incluido el máximo de 25 MiB. El receptor acepta y elige dónde guardarlo. Espera la confirmación de guardado. Para compartir pantalla, A elige el modo de visualización y decide si también permite el control. La sesión verificada no tiene límite de duración.

**Archivos grandes.** El envío por bloques evita cargar todo en memoria. La codificación Base64 agrega alrededor de un tercio de tráfico. Para un archivo de 300 GB calcula al menos 400 GB enviados y otros tantos recibidos. Comprueba el espacio, el límite por archivo de la unidad y el plan de datos. Evita suspender ambos equipos durante la transferencia. Si se interrumpe, vuelve a empezar. Una transferencia sin progreso puede cancelarse sin cerrar la conexión.

**Privacidad.** Las invitaciones contienen datos de red. Evita publicarlas. [Cloudflare STUN](https://developers.cloudflare.com/realtime/turn/) ayuda a encontrar la dirección pública y recibe tu IP al usarlo. Los archivos viajan por el [canal cifrado de WebRTC](https://www.rfc-editor.org/rfc/rfc8831.html#section-5). Kiwy los descifra en destino y verifica su integridad con SHA-256. Se guardan como archivos normales y pueden sincronizarse si eliges una carpeta en la nube. Lee las [precauciones](SECURITY.md) antes de aceptar un archivo o permitir el control.

**Si no conecta.** Asegúrate de que ambos relojes estén en hora y de que el código recibido corresponda a la sesión actual. Crea un par nuevo de códigos tras cambiar de red. Algunas combinaciones de NAT y firewall impiden la conexión. Prueba otra red sin desactivar protecciones ni abrir puertos. No hay garantía de conectividad entre todas las redes.

## Asistencia sin VPN con servidor HTTPS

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

La compilación genera una aplicación en `macos/.build/Kiwy Remote.app`. Usa `./macos/install.sh` para instalarla y actualizarla. El instalador comprueba la firma antes de reemplazar la versión anterior, rechaza una firma temporal y evita interrumpir sesiones activas. Al pasar por primera vez de una firma temporal a una estable, macOS puede solicitar Grabación de pantalla, Accesibilidad y la aprobación del servicio de desbloqueo. Si aparece una entrada activada de la versión anterior, quítala en Ajustes y agrega la copia de Aplicaciones. Comprueba los permisos en **Ajustes → Permisos de pantalla y control**.

La firma privada opcional se realiza con rcodesign 0.29.0 para Apple Silicon, instalado en `~/.local/libexec/kiwy-remote/rcodesign`. El archivo `~/.credentials/kiwy-remote-signing.env` usa permisos 600 dentro de un directorio 700. Contiene la variable `KIWY_REMOTE_SIGNING_PEM_B64` con la clave privada PKCS#8 y el certificado de firma en PEM, codificados juntos en base64. Mantén la misma identidad para cada actualización y protege el archivo como una contraseña. La firma local solo sirve para uso privado. Para distribuir a terceros utiliza Developer ID y notarización. Nunca incluyas la clave privada en un paquete, informe o repositorio.

- **Inicio** → escribe el código del otro equipo y pulsa **Conectar**. Si pausaste tu código, pulsa **Activar código** para volver a recibir solicitudes. Cerrar la ventana pausa las solicitudes. Para minimizar u ocultar Kiwy sin interrumpirlas, activa **Recibir solicitudes en segundo plano** en Ajustes. Para terminar una sesión por código, usa **Desconectar**.
- Al pasar a Mac 0.8.4, usa el **nuevo número** de Inicio para volver a vincular tus equipos. La identidad de conexión se cifra en esta Mac en `~/Library/Application Support/Kiwy Remote/Quick/`, en un archivo `.sealed` por servidor. Kiwy deja intacta la entrada anterior del Llavero y no la consulta. Revisa la confianza de cada equipo tras vincularlo.
- **Equipos** → busca un nombre o código, filtra los guardados y revisa los equipos de confianza. La estrella guarda un equipo. En **⋯** puedes cambiar su apodo o fijarlo al principio. Las invitaciones QR son de un solo uso.
- **Archivos** → **Todos** configura la carpeta de **Guardado rápido**, inicialmente Descargas. **Guardar como…** te deja elegir otro destino. Edita el nombre en la lista. Para varios archivos usa las casillas, Mayús + clic o **Seleccionar todos**. Los nombres repetidos se numeran sin sobrescribir.
- En **Ajustes → Configurar NIP de archivos** define en la Mac un NIP de 6 a 12 dígitos. Los equipos sin confianza deben escribirlo al proponer un envío a esta Mac anfitriona, también por QR. Actualiza el emisor si todavía no admite el NIP. Con un equipo de confianza basta aprobar los archivos. El control se pausa durante la elección y se conserva durante el envío.
- En Android abre **Panel de controles → Enviar archivos**. Mantén pulsado el primero para seleccionar hasta 50 por lote. La Mac recibe primero la lista y el teléfono envía únicamente los que se acepten.
- **Ajustes → Más formas de conectar** incluye **Equipos de Tailscale**, **Compartir por Tailscale** y **Asistencia con servidor**. Activa Tailscale solo si usas una de las opciones de red privada.
- **Ajustes** (⌘,) reúne desbloqueo remoto, inicio automático, cuenta, sesiones y opciones de red. Consulta [Desbloquear la Mac desde Android](android/README.md#desbloquear-la-mac-desde-android).
- **⌘W** cierra la ventana y mantiene el anfitrión en la barra de menús. **⌘Q** cierra Kiwy Remote y termina el servicio de escritorio remoto.

### Comprobar el desbloqueo sin bloquear la Mac

En **Kiwy Remote → Ajustes**, activa **Desbloqueo remoto**. Desde la versión 0.4.3 la app incluye un componente independiente llamado `dev.kiwy.remote.input`. macOS puede pedirte que lo autorices en segundo plano aunque ya hubieras aprobado la versión anterior. Si aparece **Pendiente de aprobación en macOS**, pulsa **Abrir Ajustes** y autoriza el componente de Kiwy Remote.

**Servicio de desbloqueo listo** indica que el servicio arrancó y aceptó la conexión local de la app firmada. Esta comprobación no envía pulsaciones ni bloquea la pantalla. Si el servicio tiene permiso pero no responde, espera a que aparezca la confirmación antes de probarlo desde el teléfono.

## Proyecto

Consulta [cómo contribuir](CONTRIBUTING.md), [seguridad](SECURITY.md), [licencia AGPL-3.0](LICENSE) y [avisos de terceros](THIRD_PARTY_LICENSES.md). Se conservan nombres internos, atribuciones y componentes de TailRemote para mantener la compatibilidad del protocolo. El primer historial de Kiwy Remote parte de una instantánea del código modificado en diciembre de 2026.
