# Kiwy Remote para Windows x64 · 0.8.2

En [Releases](https://github.com/Kiwy-dev/kiwy-remote/releases) descarga **KiwyRemote-Setup-x64.exe** y cierra la versión anterior. El instalador funciona por usuario. La alternativa portátil está dentro del ZIP. Instala Microsoft Edge WebView2 Runtime. Para el modo Tailscale instala también la VPN y habilita MagicDNS y HTTPS en tu red. La versión completa incluye los modos sin VPN y el anfitrión de Tailscale. La vista previa independiente de asistencia solo incluye los modos sin VPN.

## Inicio, Equipos, Archivos y Ajustes

- **Inicio** muestra tu número, el campo para conectar y hasta cinco equipos recientes. Si ya tienes un número, puedes verlo aunque esté inactivo. **Activar mi número** permite recibir solicitudes. El botón **Cómo conectar** abre la guía dentro de la página.
- **Equipos** reúne el historial local y los guardados. Busca por nombre, alias o número. Combina los filtros **Guardados** y **Aceptación automática**. Selecciona una fila para guardar el equipo, cambiar el permiso, editar el alias u olvidarlo.
- **Archivos** muestra las carpetas de Descargas para los envíos por Tailscale. Al recibir un archivo por número o QR, eliges la ruta en el momento de aceptar.
- **Ajustes** reúne las actualizaciones, las invitaciones por servidor propio y las opciones de **Tailscale y Escritorio remoto**. Puedes abrir **Usar QR** directamente desde Inicio para intercambiar una invitación y una respuesta sin servidor de vinculación.

## Conectar por número · Vista previa 0.8.2

1. Abre **Inicio** en Windows. Ambos equipos deben usar el mismo servidor de confianza. Kiwy propone `https://kiwy-remote-quick.kiwystudio.workers.dev`. En **Opciones de conexión** puedes cambiar tu nombre y el servidor antes de activar el número. Si usas otro servidor necesitas un servicio [Quick compatible](../pairing/QUICK.md) en `/v2/live`.
2. Pulsa **Activar mi número** y comprueba el dominio. Windows crea una identidad diferente para cada servidor y la protege con DPAPI del usuario local. Se confía en el servidor para dirigir llamadas e identificar equipos. Recibe el identificador privado de su servicio, el nombre, el número y los datos de conexión. Cloudflare recibe tu IP por STUN. El video y los archivos viajan entre equipos.
3. En la computadora que podría compartir pantalla, mantén **Inicio** o **Equipos** en primer plano y comunica los 12 dígitos. Desde el visor escribe el número y pulsa **Conectar**. Si tu número está inactivo, confírmalo para iniciar la llamada en el mismo paso. La persona que recibe comprueba el número y decide entre **Aceptar llamada** y **Rechazar**. El nombre lo proporciona el interlocutor. La aceptación enlaza los equipos, sin conceder acceso a archivos, pantalla ni control.
4. La llamada entrante vence en 60 segundos y la negociación tiene hasta dos minutos. Una sesión activa continúa hasta que alguien la cierre o se corte el enlace. La señalización deja de ser necesaria después del intercambio. Para recibir otra llamada vuelve a activar el número. Puedes cambiar entre Inicio y Equipos sin cortar la espera. Abrir otra sección o minimizar la ventana desconecta el servicio.
5. Una vez conectado elige **Guardar este equipo**. En **Equipos** puedes asignar un alias en **Editar equipo** y pulsar **Conectar** con un solo clic sin teclear el número. Se utiliza el servidor original y se comprueba la identidad guardada. Se vuelve a pedir confirmación salvo que el receptor haya autorizado la aceptación automática. Si su identidad cambió, verifica el cambio por otro medio antes de usar **Olvidar**.
6. En el equipo que recibe llamadas, tras una primera conexión verificada, guarda el equipo y activa tu número en el servidor original. En **Equipos** selecciona el equipo guardado, marca **Aceptar conexiones automáticamente** y confirma los dos números y el servidor. Está desactivado de inicio. Solo se acepta la llamada si **Inicio** o **Equipos** sigue en primer plano con tu número activo y coinciden las identidades completas de ambos equipos en ese servidor. Si el nombre cambia, la comprobación sigue usando las identidades. Si cambia una identidad debes verificarlo por otro medio antes de retirar el permiso y vincular de nuevo.
7. Durante una llamada automática verás qué equipo se conectó y podrás elegir **Terminar** o **Quitar confianza y terminar**. También puedes desmarcar la opción en el historial, quitar el equipo de guardados u olvidarlo. Compartir pantalla, conceder control, elegir archivos y aceptar cada envío siguen requiriendo acciones explícitas. No se recibe ninguna llamada con la aplicación cerrada.
8. El historial local protegido registra hasta 60 equipos o sesiones, incluidos hasta 30 guardados. Las conexiones manuales por QR se registran sin número reutilizable. Solo en el visor de un equipo guardado, **Guardar miniatura local** pide confirmación para guardar un fotograma de 192 × 108. Puedes borrar la imagen, olvidar el equipo o borrar los recientes sin guardar. El historial no contiene códigos de vinculación, archivos ni permisos de acceso.

## Directo sin VPN ni servidor de vinculación · Vista previa 0.8

1. En Windows abre **Inicio → Usar QR** y busca la opción de invitación directa en el otro dispositivo. En **Opciones de red** puedes ajustar cómo se buscan las rutas. La opción entre redes consulta a Cloudflare por STUN y expone tu IP al hacerlo. Puedes desmarcarla para omitir STUN. Sin ruta directa entre los equipos la conexión falla. No hay retransmisión TURN ni cambio automático a otro modo.
   - Si Android en la misma Wi-Fi no consigue resolver el nombre local mediante mDNS, puedes marcar **Incluir mi IPv4 local en el código** en Windows. Se desactiva tras ese intento. Quien reciba el QR o el código verá tu IPv4 local. Kiwy solo incluye una dirección privada de una interfaz Wi-Fi o Ethernet activa con puerta de enlace IPv4 y omite adaptadores virtuales o VPN reconocibles. Si hay varias direcciones posibles o ninguna, te avisa y detiene el intento.
2. Quien quiera mostrar su pantalla elige **Crear invitación**. La otra persona pulsa **Tengo una invitación** e introduce el código completo que empieza por `K1O.`. Devuelve la respuesta `K1A.` al primer equipo. Ambos códigos contienen datos de red sin cifrar. Usa un canal privado o muestra el QR en persona. Windows admite pegar texto, copiar el QR y leerlo localmente en **Leer QR de imagen** mediante ZXing.Net. Usa un PNG o JPEG de hasta 4 MiB, 4096 píxeles por lado y 8 megapíxeles con un solo QR. La imagen no sale de la PC. Cuando el código no cabe en el QR usa **Copiar código**.
3. Antes de cinco minutos, comparen los cinco grupos de cuatro caracteres en persona o por llamada de confianza. Si hay alguna diferencia, cierren el enlace. Solo cuando ambos hayan confirmado se habilitan las acciones. La sesión activa no tiene un límite de duración.
4. En Directo y Por código cualquiera puede elegir y enviar un archivo de 1 byte hasta 300 GB (300 000 000 000 bytes) entre equipos con transferencia v2. Con un equipo v1 rige el límite anterior de 25 MiB. El destinatario debe pulsar **Aceptar y guardar como…** y elegir una ruta local nueva. La recepción muestra la ruta final. El transporte se cifra con DTLS. Se comprueban tamaño, orden y SHA-256 antes de guardar, sin abrir ni sobrescribir el archivo. La verificación no acredita que el contenido sea seguro. Windows permite una transferencia a la vez fuera de una sesión de pantalla. El archivo se procesa por bloques y se guarda con un nombre temporal en el destino. Al cancelar, perder el enlace o pasar dos minutos sin progreso, se descartan los datos parciales. No hay reanudación.
5. Quien inició la invitación pulsa **Elegir pantalla** y el otro equipo acepta el visor. En Windows selecciona una ventana para solo vista. Para permitir control, comparte la pantalla completa en una PC con un solo monitor y acepta la confirmación adicional. Con control activo puedes elegir **Retirar control** o salir con **Ctrl + Alt + F8**. Windows bloquea archivos mientras comparte la pantalla y requiere terminar cualquier transferencia antes de compartir.
6. Al terminar la asistencia también se cierra el enlace directo. Si se pierde la conexión, vuelve a intercambiar los códigos. No hay reconexión automática, audio ni acceso a la pantalla de inicio de sesión en este modo.

Consulta la [especificación y las pruebas entre plataformas](../pairing/DIRECT.md).

## Asistencia con servidor HTTPS · En desarrollo

1. En **Ajustes → Con servidor propio**, escribe el origen HTTPS del servidor de vinculación de confianza y un alias. El servidor debe estar configurado y ser accesible desde ambos dispositivos. Si las redes no permiten una conexión directa, se requiere TURN configurado en el servidor.
2. La persona que muestra su escritorio elige **Crear QR para compartir esta PC**. La otra persona usa el mismo servidor y escanea el QR en un dispositivo compatible o pega el enlace o los 12 dígitos en **Abrir el visor con código**.
3. Comprueba el alias y compara los seis dígitos por otro medio. Si difieren, termina la asistencia. Ambos deben confirmar antes de abrir el visor.
4. En Windows el anfitrión elige la fuente en el selector del sistema. Compartir una ventana o usar varios monitores permite solo ver. Con un único monitor compartido completo, el anfitrión puede autorizar teclado y ratón durante la sesión. El control permanece desactivado si no se puede registrar la salida de emergencia o si el otro dispositivo no admite control.
5. En el visor haz clic en el video para capturar las teclas. F8 regresa a los controles. En la PC anfitriona, **Retirar control** deja solo el video. Mientras está activo el control, **Ctrl + Alt + F8** termina la asistencia. También puedes usar **Terminar asistencia** o cerrar la ventana. Minimizar la ventana anfitriona detiene esta asistencia.
6. Este modo no ofrece audio, archivos, control del escritorio seguro ni acceso antes del inicio de sesión. El teclado remoto de Windows admite teclas habituales y combinaciones básicas. El visor usa WebView2 integrado para WebRTC con recursos locales, sin abrir un navegador externo. Las credenciales de la sala se mantienen en memoria en la aplicación WPF. El panel solicita cerrar la sala al salir. Sin conexión, la sala vence en el servidor.

## Conectar dos equipos por Tailscale

1. En la PC que vas a controlar abre **Ajustes → Tailscale y Escritorio remoto → Compartir esta PC**. Confirma el nombre y la IP de la Mac o del teléfono. Si es tu dispositivo de confianza marca **Recordar este dispositivo durante 30 días**. Pulsa **Autorizar y mostrar QR**. Puedes agregar hasta 16 dispositivos. Cambiar manualmente la lista reinicia el acceso. El vencimiento de un permiso cierra solo las sesiones del equipo afectado mientras queden otros autorizados.
2. En Android escanea el QR. En otra computadora pega la dirección privada y guárdala en **Conectar por Tailscale**. Inicia sesión con la identidad que Tailscale acredita en ese dispositivo. El permiso permite control, audio y transferencia de archivos. El enlace solo identifica al anfitrión.
3. Para conservar la sesión, elige recordarla en ambos extremos. El anfitrión guarda una sesión por dispositivo y los favoritos mediante DPAPI del usuario de Windows. La fecha de autorización limita incluso las sesiones recordadas. Una sesión temporal dura hasta 8 horas y la autorización de una sola vez termina al dejar de compartir o a las 24 horas.
4. Minimiza la ventana para seguir compartiendo. Al cerrar, el proceso auxiliar se detiene. En **Ajustes**, la copia instalada permite iniciar la app minimizada al entrar en Windows y compartir con los equipos recordados. Esta opción requiere confirmación y viene desactivada. Para reanudar manualmente pulsa **Compartir con autorizados**. Tras un fallo temporal de la VPN, el anfitrión reintenta hasta seis veces con pausas de 2, 4, 8, 16, 30 y 60 segundos. Solo recupera permisos recordados y vigentes del mismo equipo y perfil. **Dejar de compartir** cancela los reintentos.
5. **Dejar de compartir** termina la transmisión, descarta permisos temporales y desactiva el inicio automático. **Cerrar sesiones** invalida los inicios recordados. **Retirar acceso** elimina el permiso del dispositivo seleccionado. Tailscale Serve puede conservar la ruta privada del puerto 7443 hacia 127.0.0.1:17581. Reserva ese puerto para Kiwy.

En **Conectar por Tailscale** se muestran los equipos que Tailscale detecta y su disponibilidad en Kiwy. Puedes guardarlos en Favoritos, abrir el visor y elegir **Guardar captura…** para guardar el contenido visible en PNG.

Para compartir archivos sin mostrar el escritorio, en **Ajustes → Tailscale y Escritorio remoto** elige una **Carpeta de intercambio** dedicada. En **Compartir esta PC** pulsa **Solo carpeta**. Es temporal y no permite control. Todos los equipos autorizados con ese permiso ven los archivos del primer nivel de la misma carpeta. La carpeta de intercambio es distinta de los envíos a **Descargas** organizados por equipo.

## Recibir asistencia desde una Mac

En **Compartir esta PC → Guía para entrar desde una Mac** encontrarás los pasos para verificar el dispositivo antes de autorizarlo. Abre Kiwy en la Mac, pulsa la opción para usar un enlace de Tailscale, pega el enlace de Windows e inicia sesión. Para asistencia sobre el escritorio abierto selecciona **Conectar**. No hace falta activar Escritorio remoto para compartir una sesión de Windows que ya está abierta y desbloqueada.

## PC bloqueada

Kiwy usa la sesión interactiva para compartir. Para entrar a una PC bloqueada usa el [Escritorio remoto de Microsoft](https://learn.microsoft.com/windows-server/remote/remote-desktop-services/remotepc/remote-desktop-allow-access). En Windows Pro, Enterprise o Education revisa **Ajustes → Tailscale y Escritorio remoto → Escritorio remoto de Microsoft → Abrir ajustes de Escritorio remoto** con el administrador. Mantén la autenticación de nivel de red y limita el acceso en el firewall y en Tailscale a las máquinas autorizadas. Evita publicar el puerto en Internet. Windows Home solo puede actuar como cliente de este modo.

- Desde Windows selecciona la dirección en **Conectar por Tailscale → Entrar a Windows bloqueado**. En el cliente de Microsoft pulsa **Ctrl + Alt + Fin** para la pantalla de seguridad.
- En macOS 0.5 y Android 0.14 abre la ficha de la PC después de iniciar sesión en Kiwy y pulsa **Entrar a Windows**. Compara el código de 12 caracteres con **Kiwy Remote → Ajustes** en esa PC por un medio de confianza. Cancela si difiere. Usa una cuenta local autorizada para Escritorio remoto y su contraseña de Windows. El PIN de Windows Hello no sirve para este modo.
- El cliente nativo usa IronRDP con NLA y verifica la huella SHA-256 completa del certificado de Windows obtenido desde Kiwy por HTTPS. La primera prueba requiere una sola identidad vigente en el almacén Remote Desktop de la PC, el puerto predeterminado y una dirección IPv4 de Tailscale. Si cambia el certificado vuelve a compartir desde Windows. Mantén Kiwy abierto y compartiendo en la cuenta de destino, la sesión de usuario iniciada, la PC despierta y Tailscale conectado. Esta versión no ofrece acceso tras un reinicio antes del primer inicio de sesión ni acceso mediante puerta de enlace o autenticación de dominio externa.
- Microsoft valida la cuenta de Windows por separado y puede desconectar al usuario local. Revocar un permiso en Kiwy solo afecta a Kiwy. La aplicación no habilita RDP ni cambia el firewall o las políticas del sistema.

## Pasar datos

En Windows, **Archivos** muestra los equipos que enviaron archivos a esta PC y la ruta de cada carpeta. Puedes abrirla con Intro o con **Abrir carpeta**. Las nuevas transferencias a Descargas se guardan en **Descargas → Kiwy Remote → Equipo-…**, por identificador de dispositivo. **Abrir Descargas** permite revisar archivos anteriores. Los envíos con destino explícito al escritorio, una carpeta o el portapapeles conservan ese destino. Ningún archivo anterior se mueve ni se borra al retirar un permiso.

Desde la pestaña de Android o la barra del visor de Mac abre **Pasar datos**. Puedes enviar varios archivos o una carpeta comprimida en ZIP a Descargas. Para bajar archivos, copia un archivo local en el Explorador o Finder y elige recibir en el visor. Solo se ofrece el primer archivo regular no vacío. Si son varios, comprímelos antes de copiarlos. Los documentos, fotos, videos, instaladores y ZIP se transfieren como archivos. El portapapeles manual admite texto y enlaces. En una sesión de Windows las transferencias requieren que Kiwy siga compartiendo en la misma cuenta. Para audio y asistencia compartida usa **Conectar**.

## Actualizaciones de Windows

La edición completa consulta las publicaciones de GitHub al abrirse y cada seis horas. En **Ajustes → Buscar actualizaciones** también puedes comprobarlo manualmente. Descarga el instalador de Windows correspondiente, comprueba su SHA-256 y vuelve a verificarlo antes de ejecutarlo. Cierra los visores, termina las sesiones y desconecta tu número antes de aceptar la instalación. La actualización conserva el identificador de la instalación anterior.

## Instalación y desarrollo

Para desinstalar usa **Configuración → Aplicaciones → Aplicaciones instaladas → Kiwy Remote**. Se eliminan el inicio automático, los permisos y las sesiones del anfitrión. Se conservan los enlaces y el perfil del visor. Cierra las sesiones del visor antes de desinstalar.

Compila en Windows x64 con Visual Studio 2022 Build Tools para C++, Windows SDK, CMake 3.24+, .NET SDK 10 y PowerShell 7. Ejecuta `./windows/build-kiwy.ps1` desde la raíz. El resultado queda en `dist/KiwyRemote-Windows-x64`. Los scripts build.ps1 y release.ps1 de windows corresponden a TailRemote. Consulta el flujo Kiwy Windows installer para empaquetar mediante Inno Setup. Conserva las licencias y el código correspondiente al distribuir.

El instalador preliminar carece de firma comercial. Las pruebas automatizadas no cubren una sesión completa de escritorio ni la reproducción de audio entre equipos físicos.

## Pruebas reproducibles

Con .NET 10, `dotnet run --project windows/Checks -c Release` valida sin red una actualización simulada desde 0.8.1 a `windows-v0.8.2`. Verifica la selección de `KiwyRemote-Setup-x64.exe`, su URL, el rechazo de versiones anteriores y el rechazo de un instalador modificado.

Desde la raíz, ejecuta `dotnet run --project windows/Checks -c Release` para validar direcciones, permisos, recuperación, invitaciones simuladas y carpetas. Con C++20 en Mac puedes ejecutar `clang++ -std=c++20 -Wall -Wextra -Werror windows/tests/test_kiwy_pair.cpp -o "$TMPDIR/kiwy-pair-check" && "$TMPDIR/kiwy-pair-check"`. El build de Windows con `./windows/build-kiwy.ps1` añade la persistencia con DPAPI y la prueba de escritura de archivos en un directorio temporal.

Para comprobar la vinculación nativa desde la raíz con .NET 10 y Node.js 22+, ejecuta `dotnet run --project windows/Checks -- --local-pairing`. Arranca el servicio real en un puerto efímero de 127.0.0.1 y prueba dos clientes de Windows, tanto con el contenido del QR como con los dígitos. La adaptación a HTTP existe únicamente dentro de la prueba. El panel de Windows exige HTTPS.


En una PC Windows con Narrador y escala de 200 %, recorre las pestañas solo con teclado. Comprueba que al iniciar se ven Inicio, Equipos, Archivos y Ajustes sin ninguna guía emergente. Con un número activo, alterna entre Inicio y Equipos, prueba los filtros y confirma que la recepción se detiene al cambiar a Ajustes. Selecciona Usar QR y comprueba que la página de invitación desaparece al volver a Inicio. En **Compartir esta PC**, autoriza un Android de prueba y comprueba que el QR anuncia el control por Tailscale. Verifica la conexión desde ese teléfono y confirma que otro dispositivo sin autorización no entra. En **Con servidor**, compara el código con el otro equipo, confirma en ambos y comprueba la selección de fuente. Prueba una ventana en solo vista, luego un único monitor con control autorizado, retirada del permiso y salida por teclado. Verifica que la invitación vencida o cerrada no funciona y que un cambio de monitor retira el control.

La prueba opcional `node windows/Checks/assistance.cjs` usa Playwright y Chromium ya instalados. Admite `PLAYWRIGHT_PATH` y `CHROMIUM_PATH` si están fuera de las rutas normales. Con dos páginas locales aisladas y una animación sintética prueba la transmisión WebRTC, clic, teclado, F8 y revocación sin capturar la pantalla física. El selector de Windows y la aplicación de entradas al escritorio requieren una prueba aparte en Windows real.

La prueba `node windows/Checks/direct.cjs` usa las mismas dependencias con STUN desactivado. Verifica dos extremos Chromium, comparación independiente de SHA, confirmación mutua, paquetes de archivo en ambos sentidos y la negociación de una pantalla sintética por un segundo enlace WebRTC. `dotnet run --project windows/Checks -c Release` comprueba la transferencia real con archivos temporales, límites, mensajes desordenados, cancelación y protección ante sobrescritura.

En Windows prueba además **Directo** con Narrador y teclado. Verifica que al rechazar un archivo o cancelar el destino no se guarde nada, que el archivo aceptado aparezca solo en la ruta elegida y que no sea posible aceptar archivos al compartir esta PC. Comprueba la lectura del QR en otro dispositivo y repite con el código pegado, elige una ventana en solo vista y prueba el control y la salida de emergencia con una pantalla completa.

La comprobación opcional `dotnet run --project windows/Checks -c Release -- --quick-loopback PUERTO CERTIFICADO.pem` requiere un servicio de prueba Quick en 127.0.0.1 con TLS. Solo el ejecutable de pruebas admite fijar ese certificado local. Comprueba la identidad, rechazo, segundo intento, aceptación y códigos sintéticos entre dos clientes. Los tests de almacenamiento usan archivos temporales de hasta 25 MiB más 17 bytes y validan el límite de 300 GB con metadatos, sin transferir 300 GB.

En Windows prueba **Inicio** con Narrador, rechazo y aceptación. Al volver a llamar comprueba que el anfitrión sigue teniendo que aceptar. Guarda una miniatura desde el visor y valida que **Olvidar** la elimina. Verifica la cancelación en mitad de una transferencia y la protección del destino si aparece otro archivo con el mismo nombre.

### Vista previa independiente de asistencia

Desde la raíz puedes compilar únicamente la interfaz de asistencia temporal de WPF.

```sh
dotnet publish windows/KiwyRemote -c Release -r win-x64 --self-contained true -p:KiwyAssistanceOnly=true -p:RestoreLockedMode=true -o dist/kiwy-assistance
```

Esta compilación no inicia KiwyHost ni lee los ajustes de Tailscale. Requiere Windows x64 con WebView2 Runtime actualizado. **Usar QR** funciona sin servidor de vinculación. Para el número de **Inicio** y **Con servidor propio** necesitas un servicio compatible de confianza con HTTPS. Extrae el paquete completo antes de ejecutar KiwyRemote.exe. No incluye instalador, firma comercial, RDP ni el anfitrión de red privada.
