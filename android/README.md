# Kiwy Remote para Android

Aplicación nativa para teléfonos ARM64 con Android 9 o posterior. La APK de prueba usa una firma local de desarrollo. La app abre el escritorio con WebRTC sin WebView y solicita la cámara solo al escanear un QR. No requiere permiso de micrófono ni de almacenamiento general.

## Actualizar la aplicación

Desde 0.20.0 se publica **Kiwy Remote** (`dev.kiwy.remote`) en [GitHub Releases](https://github.com/Kiwy-dev/kiwy-remote/releases). Elige `Kiwy-Remote-Android-arm64.apk`. Si la app principal anterior no tiene buscador, abre la APK desde Descargas y pulsa **Actualizar**. Conserva tu instalación y tus datos.

**Kiwy Remote Prueba** 0.18.0 y 0.19.0 (`dev.kiwy.remote.trial`) consultan ese mismo archivo. El aviso permite instalar la app principal por separado. Prueba conserva sus propios permisos, datos y sesiones. Los equipos de Prueba se deben vincular de nuevo en la app principal. Si tienes las dos aplicaciones, usa **Kiwy Remote** para las siguientes actualizaciones. Prueba puede repetir el aviso porque conserva su versión.

En la app principal abre **☰ → Ajustes → Buscar actualizaciones**. En la versión 0.20.1 se llama **Configuración**. Si hay una nueva versión, elige **Descargar** y confirma **Actualizar** en Android. Kiwy verifica el SHA-256 publicado antes de abrir el instalador. Si Android solicita permiso para instalar desde esta fuente, puedes retirarlo al terminar.

## Inicio

En 0.20.5, el número habitual se llama **ID fijo**. Para recibir soporte, toca **Crear ID temporal** en Inicio. Si recibes solicitudes en segundo plano, toca primero **Detener recepción**. El número nuevo vence en 10 minutos y sirve para una solicitud. Kiwy usa el nombre «Asistencia temporal», pide autorización y mantiene tu ID habitual oculto hasta que pulses **Mostrar ID fijo**. Cuando termines, vuelve a activar la recepción en segundo plano si la necesitas.

1. Para **controlar otro equipo**, escribe sus 12 dígitos en **Conectar a otro equipo** y pulsa **Conectar**. También puedes tocar un equipo en **Recientes**. Si la Mac cambió de número al actualizar a 0.8.4, escribe el código nuevo de su pantalla de Inicio y vuelve a guardarla. La primera vez, comprueba el dominio del servidor antes de aceptar.
2. Para **recibir una llamada en primer plano**, pulsa **Activar ID fijo** y mantén abierta **Recibir conexiones**. Comparte el número con la persona indicada. Comprueba su nombre y código antes de pulsar **Aceptar**. Si quieres que vea la pantalla, toca **Compartir este Android** dentro de esa sesión. El control y los archivos se autorizan por separado.
3. **Desactivar ID fijo** cierra la recepción en primer plano. Si aparece **Inactivo**, pulsa **Activar ID fijo** para volver a recibir llamadas.
4. **☰ → Equipos** busca por nombre, apodo o número y filtra por guardados o de confianza. Desde **⋯** puedes guardar, cambiar el apodo, administrar la confianza u olvidar el equipo. **☰ → Archivos** abre Descargas. Si guardaste el archivo en otro lugar, búscalo en la carpeta elegida.

## Ajustes en Android 0.20.5

En **☰ → Ajustes**, toca **Nombre visible** para cambiar cómo te ven los demás. En **Conexión** puedes revisar los equipos de confianza, configurar los gestos y elegir el servidor. **Visor** reúne la calidad de imagen y el cursor. En **Panel de atajos** elige los comandos de macOS y Windows. El número de versión aparece junto a **Buscar actualizaciones**.

En **Servidor** puedes cambiar la dirección HTTPS o pulsar **Usar servidor de Kiwy → Guardar**. Ambos dispositivos deben usar el mismo servidor [Quick v2](../pairing/QUICK.md). Por defecto se usa `https://kiwy-remote-quick.kiwystudio.workers.dev`. Cada servidor tiene una identidad, un número estable de 12 dígitos y una lista de equipos propios. El servidor confirma las identidades y la credencial se protege localmente con Android Keystore. Cloudflare STUN recibe la IP pública para buscar una ruta directa. Algunas redes impiden el enlace. Reinstalar o borrar los datos puede cambiar tu código.

El historial y las miniaturas se guardan en el dispositivo. Si cambia la identidad de un número, Kiwy bloquea la llamada. Comprueba el cambio con el dueño por otro canal antes de olvidar el registro.

### Recibir llamadas y elegir en quién confiar

En **☰ → Ajustes → Equipos de confianza**, elige un equipo que hayas guardado y verificado. Revisa el nombre, el número y el servidor. Marca **Aceptar llamadas automáticamente** y pulsa **Guardar**. Si Kiwy te pide verificar la identidad, confirma primero una llamada por código. El permiso se aplica solo a las llamadas de ese equipo a este teléfono.

- **Con Kiwy abierto.** Deja visible **Recibir conexiones**. Los equipos autorizados pueden conectarse mientras el teléfono esté desbloqueado.
- **Si bloqueas el teléfono con esa pantalla abierta.** Puedes marcar también **Esperar a que desbloquee el teléfono** para tu Mac y guardar el cambio. Si Android mantiene activa la app, Kiwy espera hasta 55 segundos. Al desbloquear y volver a esa pantalla, acepta la llamada si sigue vigente y las identidades coinciden.
- **Mientras usas otras apps.** Activa **☰ → Ajustes → Recibir solicitudes en segundo plano** y permite las notificaciones. Tienes hasta 55 segundos para abrir o rechazar la solicitud. Toca **Revisar** o, si ya autorizaste ese equipo, **Conectar**. Si el teléfono está bloqueado, desbloquéalo para continuar. La notificación permanece hasta que pulses **Detener** o Android cierre el servicio. Si reinicias el teléfono, vuelve a activarlo.

**Llamada automática** indica que el equipo entró sin otro aviso. Usa **Cerrar conexión** para desconectarlo. Compartir la pantalla, autorizar control o recibir cada archivo sigue requiriendo una decisión tuya. Desmarca la casilla en la sesión o elige **Equipos → ⋯ → Quitar confianza** para volver a confirmar cada llamada. **Olvidar equipo** y **Borrar historial y guardados** también eliminan la autorización.

Mientras ves video de un equipo guardado puedes tocar **Guardar miniatura**. Se guarda un solo cuadro remoto en los archivos privados de este Android. No se captura la pantalla local. Usa **Equipos → ⋯ → Olvidar equipo** para retirar la miniatura y el registro o **Borrar historial y guardados** para vaciar la lista de ese servidor.

Cuando llamas por código a una Mac que ya permitió a este teléfono ver y controlar la pantalla automáticamente, Kiwy abre el visor al recibir la oferta de la Mac. Si la Mac comparte una sola ventana, el control queda en pausa. El permiso de compartir la pantalla de Android sigue siendo independiente.

## Panel lateral del visor desde 0.20.1

En **Inicio**, **Directo** y **Asistencia temporal**, toca la pestaña izquierda o deslízala hacia el centro. La imagen ocupa el área disponible tanto en horizontal como en vertical. Toca fuera o pulsa Atrás para cerrar el panel. **Cerrar conexión** termina la sesión. En **Ajustes → Panel de atajos → Mantener abierto** puedes evitar el cierre automático.

- Cuando te autoricen y veas la imagen, usa **Puntero y zoom**. Con un dedo mueves el cursor y con un toque haces clic. En un escritorio, toca con dos dedos para el clic derecho y deslízalos juntos para desplazar. Separa los dedos para ampliar.
- Para macOS y Windows, **Teclado** permite escribir. En el panel se muestran hasta seis atajos compatibles según tus preferencias. **Todos los atajos** abre la lista completa. Mac incluye Spotlight y Cambiar app. Windows incluye el Administrador de tareas y Alt + Tab. En estos modos no se envían Ctrl + Alt + Supr ni atajos de la tecla Windows. Copiar y pegar actúan en el equipo remoto.
- Al ver otro Android, el panel ofrece gestos y ajustes de zoom. Para recibir una conexión desde una Mac o PC, abre **Inicio → Activar código**, deja visible **Recibir conexiones** y marca ese número desde la computadora. En el celular elige **Aceptar → Compartir este Android** dentro de la sesión y autoriza la pantalla y, si lo deseas, los gestos.
- En **Inicio**, usa **Guardar equipo** y después **Guardar miniatura** para recordar el escritorio.
- En **Inicio** y **Directo**, al ver una Mac compatible, **Enviar archivos** abre el selector y conserva el permiso de control que la Mac mantenga activo. Si aparece un aviso de actualización, actualiza Kiwy en la Mac y vuelve a conectar. En Windows y Android envía el archivo antes de compartir la pantalla.
- Si la Mac solicita el **NIP de Kiwy**, verifica el destino y el archivo. Usa el NIP que se configuró en Kiwy en esa Mac. El teléfono lo envía por la sesión cifrada para ese envío y no lo guarda. El receptor todavía debe aceptar el archivo.

## Archivos en Por código y Directo

Para una Mac compatible, mantén pulsado el primer archivo y selecciona hasta **50 archivos**. Kiwy envía primero los nombres y tamaños. La Mac elige cuáles acepta y el teléfono envía solo esos archivos, uno a uno. Si te pide un NIP, se usa para toda la selección. Si cancelas o hay un error, se detiene el resto del envío. En versiones anteriores, el selector admite un solo archivo.

Con dos equipos compatibles con v2 el límite por archivo es de **300 GB decimales**. Elige archivos de tamaño conocido y mantén la conexión hasta que el receptor confirme el guardado. Kiwy lee bloques de 36 KiB y comprueba el tamaño y SHA-256 al final. La transferencia usa WebRTC cifrado. No genera una segunda copia completa en la caché.

Al elegir un archivo o un destino, Kiwy inicia un servicio de transferencia en primer plano para mantener la conexión mientras el selector de Android ocupa la pantalla. El servicio se detiene al cancelar el selector, al finalizar el envío o la recepción y al desconectar. Durante el traslado, Kiwy mantiene activa su propia pantalla mientras esté visible.

Para ver el progreso y **Detener** desde la notificación, pulsa **Activar avisos de transferencia** si aparece. La [autorización de notificaciones de Android](https://developer.android.com/develop/ui/compose/notifications/notification-permission) es opcional para archivos. Siempre puedes volver al selector y cancelar o pulsar **Cancelar transferencia** en Kiwy. En Android 15 o posterior, mantén Kiwy visible durante envíos muy largos. El sistema [limita el tiempo de los servicios de sincronización en segundo plano](https://developer.android.com/develop/background-work/services/fgs/timeout). Si se agota, vuelve a Kiwy e inicia la transferencia otra vez.

En Android el selector crea un destino vacío y el proveedor escribe en él durante la transferencia. **No abras el archivo hasta que Kiwy confirme que está verificado.** Elige un destino con espacio suficiente y permiso para crear y eliminar documentos. Si se cancela o falla, Kiwy intenta eliminar la copia parcial. Si el proveedor no admite limpieza o permisos persistentes y Android cierra la app, comprueba manualmente el destino antes de reintentar. Una transferencia sin avance se cancela a los dos minutos. No se reanuda después de una desconexión.

Con versiones anteriores se mantiene un límite de **25 MiB** y se verifica el contenido en caché antes de guardarlo. El contenido no se abre ni se ejecuta automáticamente. Una verificación correcta confirma integridad, pero aún debes confiar en quien envía el archivo.

## Directo por QR o código largo

En **Inicio** toca **Usar QR**. No necesitas Tailscale, una cuenta ni un servidor de vinculación. En esta modalidad cualquiera de los dos equipos puede enviar archivos. Quien crea la invitación también puede ofrecer su pantalla.

1. Para conectar desde redes distintas, deja activo **Buscar conexión por Internet**. Cloudflare STUN conoce tu IP pública al buscar rutas. Puedes desactivar la consulta de STUN en cada equipo. Esta opción no limita las conexiones a tu red local. Algunas redes y tipos de NAT impiden establecer una ruta directa. Kiwy no abre puertos en tu router ni usa un servidor de retransmisión en esta modalidad. Si una interfaz tarda en responder, desde la versión 0.20.3 Kiwy puede usar una ruta de Internet detectada a partir de medio segundo o una ruta local a partir de cinco segundos. Si aparece el aviso de que STUN no obtuvo una dirección pública y no logras conectar, prueba de nuevo o cambia de red.
2. En el equipo que va a compartir pantalla elige **Crear invitación**. En el otro elige **Tengo una invitación**, escanea el QR o pega el código **K1O** y pulsa **Generar respuesta**. Usa **Copiar código** si el QR es demasiado grande o si los equipos están lejos.
3. Devuelve la respuesta **K1A** a quien te invitó. En el primer equipo elige **Recibir respuesta**, escanea o pega la respuesta y pulsa **Conectar**. Ambos códigos caducan a los cinco minutos de crear la invitación. Incluyen direcciones de red en texto codificado. Envíalos solo por un canal privado y bórralos del portapapeles después de usarlos.
4. Compara los **cinco grupos de cuatro caracteres** por voz o en persona, fuera del canal por el que recibiste los códigos. Solo si coinciden los 20 caracteres, confirma en ambos equipos. Si no coinciden, cancela. Sin ambas confirmaciones no se habilitan el envío de nombres o archivos ni la pantalla.
5. Para compartir un archivo, toca **Enviar archivo**. La otra persona debe aceptarlo y elegir el destino. Consulta los límites de transferencia de la sección anterior.
6. Para compartir desde Android, usa **Compartir este Android** y elige **Solo ver** o autoriza los gestos en esa sesión. Consulta la guía de permisos de pantalla y notificaciones más abajo. El otro equipo también debe aceptar la pantalla. Las transferencias se bloquean durante la asistencia. **Retirar control** deja solo imagen. **Detener** en la notificación o **Cerrar conexión** termina la sesión.

La sesión verificada no tiene límite de tiempo. Si se interrumpe, crea una invitación nueva. El QR de Directo no sirve para las otras opciones de conexión. Consulta el [protocolo de Directo](../pairing/DIRECT.md) para los límites y la interoperabilidad.

## Asistencia temporal sin VPN

Entra en **☰ → Ajustes → Más formas de conectar**. Usa un servidor HTTPS de vinculación que reconozcas y comprueba su dominio antes de continuar. Si la red impide una conexión directa, el servidor necesita TURN con credenciales temporales. Cada invitación se usa una vez y vence en tres minutos. Antes de aceptar, compara **los seis dígitos en ambas pantallas** con la persona a la que vas a ayudar. Si no coinciden, cancela. No compartas códigos ni QR en capturas públicas.

### Ver otro equipo

Elige **Unirme a una invitación → Escanear invitación** para el QR temporal. También puedes pegar la invitación completa o escribir la dirección del servidor y los 12 dígitos. El QR de **Controlar con Tailscale** es distinto y sirve para las conexiones privadas de la siguiente sección.

La asistencia muestra una sola pantalla sin audio ni transferencia de archivos. Los controles de la pestaña izquierda se habilitan al recibir la imagen y el permiso explícito del anfitrión. Mueve un dedo para desplazar el puntero, toca para pulsar y mantén pulsado para arrastrar. Usa dos dedos para desplazar el contenido o sepáralos para ampliar. También hay botones en **Pestaña izquierda → Puntero y zoom**. El teclado remoto solo está disponible para computadoras compatibles. El anfitrión puede pulsar **Retirar control** para seguir compartiendo solo la imagen. En el visor, **Cerrar conexión** termina la sesión. Al dejar la app, la asistencia como visor se cierra.

### Compartir este Android

1. Elige **Compartir este Android**, escribe el servidor HTTPS y pulsa **Crear invitación**. Muestra el QR a la persona indicada o dale el servidor y el código. Confirma los seis dígitos.
2. Elige **Solo ver** para mostrar la imagen. Acepta las notificaciones para mantener visible el botón **Detener**. Si lo denegaste, abre **Ajustes → Apps → Kiwy Remote → Notificaciones**. En el aviso de captura de Android elige una sola app si el sistema ofrece esa opción. La ventana de Kiwy y las apps con contenido protegido pueden verse negras.
3. Para autorizar toques o deslizamientos, pulsa **Configurar gestos…** o entra en **☰ → Ajustes → Gestos de asistencia → Abrir Accesibilidad**. Busca **Apps descargadas** o **Servicios instalados**, elige **Kiwy Remote · Gestos de asistencia** y activa **Usar el servicio**. Si Android restringe este ajuste, usa **Solo ver**. Regresa a Kiwy, elige **Ver y controlar… → Permitir esta vez** y autoriza la captura de pantalla completa. Cierra el contenido privado antes de comenzar. El servicio comprueba el nombre de la app activa para evitar gestos en Kiwy y en ventanas del sistema. No lee el texto de las ventanas. Los gestos excluyen los bordes y el teclado remoto.
4. **Retirar control** vuelve a solo imagen. Para finalizar, pulsa **Detener** en la notificación o **Terminar sesión** en Kiwy. La sesión activa no tiene límite de tiempo. Puedes desactivar el servicio de gestos en **Ajustes → Accesibilidad** cuando acabes.

### Controlar Android desde una Mac

Llama desde **Inicio** de la Mac con el código del teléfono. En Android acepta la llamada, toca **Compartir este Android** y sigue los pasos anteriores. Abre en el teléfono la app que quieras controlar.

En la Mac pulsa **Aceptar pantalla y control** y luego **Controlar pantalla**. Abre **Guía de gestos** para consultar los movimientos. Haz clic para tocar, mantén el clic un segundo para una pulsación larga o arrastra y suelta para deslizar. Para recorrer una lista, usa la rueda del mouse o dos dedos en el trackpad. Maneja los permisos y ajustes del sistema desde el teléfono.

## Encontrar computadoras automáticamente

Con Tailscale conectado, abre **☰ → Equipos**. Debajo de tus contactos, **En tu red Tailscale** muestra solo las computadoras que responden con el portal HTTPS de Kiwy. La búsqueda no inicia sesiones ni da permisos.

Toca **Abrir**. La primera vez, revisa el nombre completo del equipo y pulsa **Verificar acceso**. Marca **Recordar mi sesión si el equipo lo permite** si quieres conservarla. Viene desmarcada para los equipos nuevos que abras desde esta lista. En las siguientes conexiones, Kiwy respeta tu elección para cada computadora. Si falta un equipo, toca **Usar QR o enlace de Tailscale**.

También puedes entrar por **☰ → Ajustes → Más formas de conectar → Red privada de Tailscale**. Desde ahí, Kiwy intenta recuperar tu última sesión si la recordaste.

La app escucha los cambios de red y repite la búsqueda cada 30 segundos mientras la lista está visible. Usa las rutas individuales de la VPN, MagicDNS y las direcciones conocidas. Si Android solo expone una ruta general, usa un QR o enlace la primera vez. Cuando la computadora está apagada, Kiwy está cerrado o el anfitrión bloquea el acceso, no se puede comprobar la instalación.

### ¿Dónde encuentro mi MagicDNS?

1. Entra en [Machines de Tailscale](https://login.tailscale.com/admin/machines) con la cuenta de tu red privada. Busca la computadora que quieres controlar y abre su ficha.
2. Copia el nombre DNS completo que termina en **.ts.net**, por ejemplo **mi-pc.ejemplo.ts.net**. Si no puedes acceder a Machines, en Kiwy Remote de la computadora abre **Compartir → Copiar enlace**.
3. En Android toca **Usar enlace en lugar del QR** y pega el nombre o enlace. También puedes abrir la guía desde **¿Dónde encuentro mi MagicDNS?** en la propia app. Si la red no tiene MagicDNS habilitado, consulta al administrador de Tailscale.

## Conectar con Tailscale

1. En la Mac inicia Kiwy Remote, con Tailscale conectado. Activa Grabación de pantalla y Accesibilidad para el anfitrión instalado. Una firma local nueva puede requerir volver a autorizar la app.
2. En **Kiwy Remote → Compartir esta Mac → Vincular dispositivo**, comprueba el nombre y la IP del teléfono de tu cuenta y autorízalo. El QR muestra la dirección privada de la Mac sin credenciales. Retira el acceso desde la misma sección.
3. Inicia sesión en la app Tailscale del teléfono con la misma cuenta de la Mac y activa la VPN. En **☰ → Ajustes → Más formas de conectar → Red privada de Tailscale**, **Recordar mi sesión si el equipo lo permite** viene activado. Desmárcalo en un teléfono prestado. Toca **Escanear QR** para verificar el permiso y agregar el equipo automáticamente. También puedes elegir **Usar enlace en lugar del QR**, pegar la dirección y tocar **Continuar con Tailscale**. Kiwy usa la identidad de la VPN y comprueba la autorización del teléfono. La ficha del equipo muestra el vencimiento local cuando el anfitrión lo informa. Este QR de Tailscale evita escribir el nombre de red y no contiene credenciales.
4. **Mis equipos** conserva los equipos agregados por cuenta y red. **Guardado · Sin verificar** indica una ficha local. Pulsa **Verificar acceso** para volver a comprobarla. Estar en la VPN no garantiza que Kiwy esté compartiendo. El primer inicio de sesión agrega la Mac. Para agregar otro anfitrión, toca **Agregar** y escanea el QR o introduce su nombre corto en la misma red, su nombre MagicDNS completo o el enlace HTTPS. La app verifica el acceso antes de registrarlo. Usa **★** para ordenarlo como favorito. Un nombre DNS no autoriza el acceso. **⋯ → Quitar de mis equipos** borra la ficha y la cookie local. Puedes revocar una sesión o un dispositivo desde la Mac.
5. **Conectar** abre video H.264 con un objetivo de 30 fps y recibe el audio del sistema por WebRTC cuando el anfitrión lo proporciona. La velocidad real varía con el equipo, el movimiento y la red. Ante una interrupción de red o ausencia de video inicial, el visor permite hasta dos intentos automáticos de reconexión. Puedes cancelarlos desde la lista de equipos. Al salir se desconecta el video. La Mac debe permanecer despierta. **Cerrar sesión** invalida el acceso guardado para ese inicio de sesión.

## Windows

En Windows abre **Compartir esta PC** y autoriza el teléfono. Escanea el QR y activa el guardado en ambos dispositivos para conservar la sesión hasta el fin del permiso.

**Conectar** abre la pantalla compartida con audio. **Entrar a Windows** abre una sesión de Windows en la propia app mediante IronRDP. Esta opción puede bloquear el monitor físico. Cancelar el diálogo de acceso conserva la asistencia actual. **Desconectar sin cerrar sesión** sale del visor RDP, que no incluye audio. Requiere Windows Pro o compatible con RDP, NLA y Kiwy 0.5 activo. Compara el código de identidad con el que se ve en Ajustes en la PC antes de introducir la contraseña de una cuenta local autorizada. Revisa la [guía de Windows](../windows/README.md).

## Dónde se guardan los archivos

En Tailscale, abre **Ajustes → Archivos recibidos → Carpeta de recepción** o **Pasar datos → Carpeta de recepción** y elige una carpeta para la computadora seleccionada. Por defecto Android pregunta dónde guardar cada descarga.

1. Crea una carpeta exclusiva en Documentos. Entra en ella y pulsa **Usar esta carpeta**. El permiso del sistema permite leer y escribir en esa carpeta y sus subcarpetas.
2. Confirma el archivo y su destino antes de recibirlo. **Abrir carpeta** usa la app de archivos disponible. Abrir otra app desconecta el visor.
3. Puedes **Cambiar carpeta** o volver a **Preguntar cada vez**. Los archivos recibidos se conservan. Si asignaste la misma carpeta a más de un equipo, Android mantiene el permiso hasta que el último equipo la deje de usar.

En **Pasar datos** puedes enviar archivos, una carpeta como ZIP o texto y enlaces. Copia un archivo en la PC y pulsa **Recibir archivo de la computadora**. Confirma el nombre y el tamaño. Kiwy valida primero la descarga en un archivo temporal. Después escribe un documento nuevo en la carpeta elegida o te pregunta dónde guardarlo. Usa un proveedor que informe el tamaño inicial del documento. Si el proveedor no puede retirar una copia parcial, la app te avisará. Para recibir carpetas o varios archivos, comprímelos primero en la computadora. El selector de Android mantiene la conexión durante un máximo de dos minutos. Se necesita espacio local para el ZIP temporal o la copia de la descarga. Si se interrumpe un envío de varios archivos, revisa si el último llegó antes de reintentar. Los confirmados se excluyen del reintento. La cancelación durante una operación de red puede esperar al fin de una lectura.

## Desbloquear la Mac desde Android

1. Revisa qué dispositivos tienen acceso. En la Mac abre **Kiwy Remote → Ajustes** y activa **Desbloqueo remoto**. Si macOS pide autorización, pulsa **Abrir Ajustes** y permite el servicio de Kiwy Remote en segundo plano. Espera a que Kiwy Remote muestre **Servicio de desbloqueo listo**.
2. Deja tu sesión de macOS iniciada, la Mac despierta, Tailscale conectado y Kiwy Remote abierto. Si acabas de activar el servicio, vuelve a conectar el teléfono.
3. En el POCO abre el escritorio de la Mac y selecciona el campo de contraseña de la pantalla de bloqueo. Usa la pestaña izquierda → **Desbloquear Mac** → **Abrir teclado**. Escribe tu contraseña de macOS y pulsa Intro. Kiwy Remote envía las pulsaciones durante la sesión sin guardar la contraseña.
4. Si la pantalla no se ve o el campo no está seleccionado, cancela antes de escribir. Puedes desactivar la función en **Ajustes**.

El desbloqueo requiere una sesión de escritorio activa. No funciona durante el arranque con FileVault ni mientras la Mac está suspendida.

## Calidad de imagen

En **Mis equipos** toca el icono de ajustes arriba a la derecha. **Ajustes → Visor → Calidad de imagen** guarda la preferencia de este equipo para las próximas conexiones. En **Atajos → Pantalla y calidad** puedes cambiar de monitor o perfil. El visor se reconecta para aplicar el cambio. Alta es el valor inicial. Si el equipo ya tenía una preferencia, se conserva al actualizar. Durante la sesión, abre la pestaña izquierda para consultar la resolución recibida.

| Modo | Límite de imagen horizontal | Tope de video |
|---|---:|---:|
| Alta | 3840 × 2304 | 40 Mbps |
| Equilibrada | 2560 × 1600 | 16 Mbps |
| Ahorro de datos | 1280 × 800 | 4 Mbps |

La app mantiene las proporciones del escritorio y consulta el decodificador H.264 del teléfono. El tamaño efectivo puede ser menor por los límites del anfitrión, el perfil negociado, la resolución original o el hardware. El bitrate se adapta a la red. Para leer texto con zoom usa Alta. Para una conexión lenta o medida prueba Equilibrada o Ahorro de datos.

## Cursor

En **Ajustes → Visor → Cursor** toca Menta, Clásico u Órbita para previsualizar el clic y guardar tu elección en el teléfono. Menta viene seleccionado. El cambio se aplica al abrir el escritorio. Las animaciones distinguen clic, clic derecho, inicio de arrastre y suelta. El clic coincide con la punta de la flecha o el centro de Órbita. Un detalle naranja indica el arrastre. La app respeta la desactivación de animaciones de Android.

Los trazos y tiempos se generaron con Gemini y se adaptaron a Canvas en `PointerDesign.java` y `PointerMotion.java`. El teléfono dibuja el cursor localmente sin conectarse a Gemini ni necesitar credenciales.

## Controles en el modo Tailscale

Toca la pestaña izquierda para abrir **Atajos**. Se oculta tras cuatro segundos de inactividad, al tocar fuera del panel o al usar una tarjeta. Cuando usas el teclado, un servicio de accesibilidad o la opción **Panel de atajos → Mantener abierto**, el panel espera a que lo cierres. **Silenciar** y **Oír audio** controlan el sonido en el teléfono. **Salir** vuelve a Mis equipos sin cerrar tu sesión.

| Acción | Gesto o botón |
|---|---|
| Mover el mouse | Desliza un dedo en cualquier parte del área de video, incluidos los márgenes. Levántalo y vuelve a deslizar para continuar. |
| Clic o doble clic | Toca una o dos veces. |
| Arrastrar | Mantén el dedo hasta sentir la vibración y muévelo. |
| Clic derecho | Toca con dos dedos. |
| Desplazamiento vertical u horizontal | Desliza dos dedos juntos. |
| Escribir | **Teclado** y **Ocultar**. |
| Ejecutar una combinación | **Atajos** elige los comandos del sistema remoto. Copiar y pegar aquí usan el portapapeles remoto. |
| Ampliar o ajustar | Separa dos dedos para ampliar hasta 4×. Júntalos hasta el 100 % para volver a ver toda la pantalla. Aparece un indicador temporal del aumento. Mueve el cursor hacia un borde para recorrer el escritorio ampliado. |

### Manejo sin gestos múltiples

En la asistencia compartida y en RDP, **Puntero y zoom** permite clic derecho, mover el cursor por pasos, iniciar o soltar un arrastre, desplazar en ambos ejes, acercar, alejar y volver al 100 %. Con teclado físico abre el panel con Ctrl + Alt + Esc cuando el escritorio tiene el foco. Tab permite recorrer los botones locales. El Tab remoto se envía desde el panel de Windows o con un atajo configurado.

**Lector del equipo** envía el atajo de VoiceOver o Narrador solo tras confirmación. El lector habla en la computadora. Para oírlo en Android se necesita una sesión con audio compartido. TalkBack identifica los botones y las acciones del visor. La imagen de video no transmite la estructura accesible de las aplicaciones del otro equipo.

Desde la ficha del anfitrión, **Pasar datos → Enviar archivos** abre el selector de Android. Los archivos llegan a la carpeta de recepción del otro equipo, que por defecto es Descargas. **Portapapeles** permite enviar texto o enlaces y recibir el texto del equipo con una acción explícita. No se ejecutan instaladores.

## Tarjetas de atajos

En **Ajustes → Panel de atajos** toca **macOS** o **Windows**, elige de uno a seis comandos y pulsa **Guardar**. Para recuperar la selección inicial, pulsa **Restablecer → Guardar**. Los comandos de **Solo con Tailscale** cuentan para el límite y solo aparecen en ese modo. Las tarjetas muestran la combinación del equipo remoto. **Forzar salida** en Mac abre el cuadro de selección de aplicaciones. **Seguridad** permite entrar al cliente nativo de Kiwy cuando el anfitrión carece de servicio de desbloqueo propio. En anfitriones compatibles solicita Ctrl + Alt + Supr por el canal de control y requiere el servicio del anfitrión y [compatibilidad con la política de Windows](https://learn.microsoft.com/en-us/windows/win32/api/sas/nf-sas-sendsas). La confirmación del servicio indica que recibió la solicitud. Para abrir el Administrador de tareas directamente usa Ctrl + Mayús + Esc.

[MagicDNS de Tailscale](https://tailscale.com/docs/features/magicdns) permite ubicar un equipo por su nombre dentro de la red. El control remoto por Tailscale requiere una cuenta y un equipo autorizados.

## Compilar y probar

Se necesita JDK 17, Android SDK 35 y Build Tools 35.0.0. Configura JAVA_HOME y ANDROID_HOME si no están en las rutas de Homebrew del script. Desde la raíz del repositorio ejecuta

```sh
./android/build.sh
./android/tests/run.sh
```

Para actualizar la aplicación existente, usa el mismo almacén de firma mediante `KIWY_ANDROID_DEBUG_KEYSTORE`.

Para publicar ambas APK bajo la misma etiqueta, usa `android-vX.Y.Z` y aumenta el código de versión. El actualizador consulta las últimas 100 publicaciones de GitHub, incluidas las preliminares. Cada archivo debe conservar el nombre exacto de la tabla y tener un digest SHA-256 en la API de GitHub.

El script descarga WebRTC para Android de io.github.webrtc-sdk y [ZXing Core](https://github.com/zxing/zxing) 3.5.3 ([Apache 2.0](ZXing-LICENSE.txt)) para el QR, verifica sus hashes SHA-256 y firma la APK de desarrollo en la carpeta ignorada .build. Conserva el almacén de firma local para poder actualizar una instalación de prueba. No lo publiques. Para distribución se requiere una firma de producción, revisar las licencias y ofrecer el código fuente correspondiente.

### Compilar el cliente de Windows integrado

Además del SDK de Android necesitas Rust 1.94 o posterior, el destino `aarch64-linux-android`, Python 3 y el NDK r27d para Mac o Linux. Configura `ANDROID_NDK_HOME` con la ruta al NDK. El script `android/build.sh` compila la biblioteca y empaqueta sus avisos de licencia.
