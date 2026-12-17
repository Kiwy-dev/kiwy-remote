# Kiwy Remote para Android

Visor nativo para teléfonos ARM64 con Android 9 o posterior. La APK de prueba usa una firma local de desarrollo. La app abre el escritorio con WebRTC sin WebView y solicita la cámara solo al escanear un QR. No requiere permiso de micrófono ni de almacenamiento general.

## Actualizaciones de Kiwy Remote Prueba

Desde la 0.18.0, la APK publicada usa el identificador de la versión de prueba 0.17.0 (`dev.kiwy.remote.trial`). Conserva esa instalación. En **Configuración → Buscar actualizaciones** elige **Descargar** y confirma **Actualizar** en Android. La aplicación verifica el SHA-256 publicado en GitHub antes de abrir el instalador. Si Android solicita permiso para instalar desde esta fuente, puedes retirarlo al terminar.

La versión anterior 0.14.0 (`dev.kiwy.remote`) usa otro paquete y firma. Puede coexistir con la edición de prueba, pero no comparte sesiones. La compilación local necesita el mismo certificado para actualizar una instalación previa.

## Encontrar computadoras automáticamente

Con Tailscale conectado abre **Kiwy Remote**. En **En tu red Tailscale** aparecen las computadoras que responden con el portal HTTPS de Kiwy. Toca **Abrir** para verificar el permiso de este teléfono. La búsqueda no inicia sesiones por su cuenta.

La app escucha los cambios de red y repite la búsqueda cada 30 segundos mientras la lista está visible. Usa las rutas individuales de la VPN, MagicDNS y las direcciones conocidas. Si Android solo expone una ruta general, usa un QR o enlace la primera vez. Cuando la computadora está apagada, Kiwy está cerrado o el anfitrión bloquea el acceso, no se puede comprobar la instalación.

### ¿Dónde encuentro mi MagicDNS?

1. Entra en [Machines de Tailscale](https://login.tailscale.com/admin/machines) con la cuenta de tu red privada. Busca la computadora que quieres controlar y abre su ficha.
2. Copia el nombre DNS completo que termina en **.ts.net**, por ejemplo **mi-pc.ejemplo.ts.net**. Si no puedes acceder a Machines, en Kiwy Remote de la computadora abre **Compartir → Copiar enlace**.
3. En Android toca **Usar enlace en lugar del QR** y pega el nombre o enlace. También puedes abrir la guía desde **¿Dónde encuentro mi MagicDNS?** en la propia app. Si la red no tiene MagicDNS habilitado, consulta al administrador de Tailscale.

## Conectar

1. En la Mac inicia Kiwy Remote, con Tailscale conectado. Activa Grabación de pantalla y Accesibilidad para el anfitrión instalado. Una firma local nueva puede requerir volver a autorizar la app.
2. En **Kiwy Remote → Compartir esta Mac → Vincular dispositivo**, comprueba el nombre y la IP del teléfono de tu cuenta y autorízalo. El QR muestra la dirección privada de la Mac sin credenciales. Retira el acceso desde la misma sección.
3. Inicia sesión en la app Tailscale del teléfono con la misma cuenta de la Mac y activa la VPN. En Kiwy Remote toca **Escanear QR**. Al verificar el permiso, la computadora se agrega automáticamente. **Recordar mi sesión en este teléfono** viene activado y permite recuperar la sesión al abrir la app mientras siga vigente el permiso. Si no quieres conservarla, desmarca la opción antes de escanear. Puedes elegir **Usar enlace en lugar del QR** si no tienes la cámara disponible. Kiwy usa la identidad de la VPN y comprueba la autorización del teléfono. El QR evita escribir el nombre de red y no contiene credenciales.
4. **Mis equipos** solo muestra los anfitriones que agregaste desde este teléfono y que siguen visibles para tu cuenta y red. El primer inicio de sesión agrega la Mac. Para agregar otro anfitrión, toca **Agregar** y escanea el QR o introduce su nombre corto en la misma red, su nombre MagicDNS completo o el enlace HTTPS. La app verifica el acceso antes de registrarlo. Usa **★** para ordenarlo como favorito. Un nombre DNS no autoriza el acceso. **⋯ → Quitar de mis equipos** borra la ficha y la cookie local. Puedes revocar una sesión o un dispositivo desde la Mac.
5. **Conectar** abre video H.264 con un objetivo de 30 fps y recibe el audio del sistema por WebRTC cuando el anfitrión lo proporciona. La velocidad real varía con el equipo, el movimiento y la red. Al salir se desconecta el video. La Mac debe permanecer despierta. **Cerrar sesión** invalida el acceso guardado para ese inicio de sesión.

## Windows

En Windows abre **Compartir esta PC** y autoriza el teléfono. Escanea el QR y activa el guardado en ambos dispositivos para conservar la sesión hasta el fin del permiso.

**Conectar** abre la pantalla compartida con audio. **Entrar a Windows** abre una sesión de Windows en la propia app mediante IronRDP. Esta opción puede bloquear el monitor físico. Requiere Windows Pro o compatible con RDP, NLA y Kiwy 0.5 activo. Compara el código de identidad con el que se ve en Ajustes en la PC antes de introducir la contraseña de una cuenta local autorizada. Revisa la [guía de Windows](../windows/README.md).

En **Pasar datos** puedes enviar archivos, una carpeta como ZIP o texto y enlaces. Copia un archivo en la PC y pulsa **Recibir archivo** o **Guardar** para elegir su destino en Android. Para recibir carpetas o varios archivos, comprímelos primero en la computadora. El selector de Android mantiene la conexión durante un máximo de dos minutos. Se necesita espacio local para el ZIP temporal.

## Desbloquear la Mac desde Android

1. Revisa qué dispositivos tienen acceso. En la Mac abre **Kiwy Remote → Ajustes** y activa **Desbloqueo remoto**. Si macOS pide autorización, pulsa **Abrir Ajustes** y permite el servicio de Kiwy Remote en segundo plano. Espera a que Kiwy Remote muestre **Servicio de desbloqueo listo**.
2. Deja tu sesión de macOS iniciada, la Mac despierta, Tailscale conectado y Kiwy Remote abierto. Si acabas de activar el servicio, vuelve a conectar el teléfono.
3. En el POCO abre el escritorio de la Mac y selecciona el campo de contraseña de la pantalla de bloqueo. Usa la pestaña izquierda → **Desbloquear Mac** → **Abrir teclado**. Escribe tu contraseña de macOS y pulsa Intro. Kiwy Remote envía las pulsaciones durante la sesión sin guardar la contraseña.
4. Si la pantalla no se ve o el campo no está seleccionado, cancela antes de escribir. Puedes desactivar la función en **Ajustes**.

El desbloqueo requiere una sesión de escritorio activa. No funciona durante el arranque con FileVault ni mientras la Mac está suspendida.

## Calidad de imagen

En **Mis equipos** toca el icono de ajustes arriba a la derecha. **Configuración → Calidad de imagen** guarda la preferencia de este teléfono para las próximas conexiones. Alta es el valor inicial. Si el equipo ya tenía una preferencia, se conserva al actualizar. Durante la sesión, abre la pestaña izquierda para consultar la resolución recibida.

| Modo | Límite de imagen horizontal | Tope de video |
|---|---:|---:|
| Alta | 3840 × 2304 | 40 Mbps |
| Equilibrada | 2560 × 1600 | 16 Mbps |
| Ahorro de datos | 1280 × 800 | 4 Mbps |

La app mantiene las proporciones del escritorio y consulta el decodificador H.264 del teléfono. El tamaño efectivo puede ser menor por los límites del anfitrión, el perfil negociado, la resolución original o el hardware. El bitrate se adapta a la red. Para leer texto con zoom usa Alta. Para una conexión lenta o medida prueba Equilibrada o Ahorro de datos.

## Cursor

En **Configuración → Cursor** toca Menta, Clásico u Órbita para previsualizar el clic y guardar tu elección en el teléfono. Menta viene seleccionado. El cambio se aplica al abrir el escritorio. Las animaciones distinguen clic, clic derecho, inicio de arrastre y suelta. El clic coincide con la punta de la flecha o el centro de Órbita. Un detalle naranja indica el arrastre. La app respeta la desactivación de animaciones de Android.

Los trazos y tiempos se generaron con Gemini y se adaptaron a Canvas en `PointerDesign.java` y `PointerMotion.java`. El teléfono dibuja el cursor localmente sin conectarse a Gemini ni necesitar credenciales.

## Controles

Toca la pestaña izquierda para abrir **Atajos**. Se oculta tras cuatro segundos de inactividad, al tocar fuera del panel o al usar una tarjeta. Si la exploración táctil de accesibilidad está activa, el panel espera a que lo cierres. **Silenciar** y **Oír audio** controlan el sonido en el teléfono. **Salir** vuelve a Mis equipos sin cerrar tu sesión.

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

Desde la ficha del anfitrión, **Enviar archivo** abre el selector de Android y lo manda a Descargas. **Portapapeles** permite enviar texto o enlaces y recibir el texto del equipo con una acción explícita. No se ejecutan instaladores.

## Tarjetas de atajos

En **Configuración → Atajos de la pestaña** elige de uno a seis comandos por sistema. **Guardar** aplica tu selección y **Restablecer** recupera las cuatro tarjetas iniciales de ese sistema. Las tarjetas muestran la combinación del equipo remoto. **Forzar salida** en Mac abre el cuadro de selección de aplicaciones. **Seguridad** permite entrar al cliente nativo de Kiwy cuando el anfitrión carece de servicio de desbloqueo propio. En anfitriones compatibles solicita Ctrl + Alt + Supr por el canal de control y requiere el servicio del anfitrión y [compatibilidad con la política de Windows](https://learn.microsoft.com/en-us/windows/win32/api/sas/nf-sas-sendsas). La confirmación del servicio indica que recibió la solicitud. Para abrir el Administrador de tareas directamente usa Ctrl + Mayús + Esc.

[MagicDNS de Tailscale](https://tailscale.com/docs/features/magicdns) permite ubicar un equipo por su nombre dentro de la red. El acceso a Kiwy Remote sigue requiriendo una cuenta y un equipo autorizados.

## Compilar y probar

Se necesita JDK 17, Android SDK 35 y Build Tools 35.0.0. Configura JAVA_HOME y ANDROID_HOME si no están en las rutas de Homebrew del script. Desde la raíz del repositorio ejecuta

```sh
./android/build.sh
./android/tests/run.sh
adb -d install -r android/dist/Kiwy-Remote-Android-arm64.apk
```

El script descarga WebRTC para Android de io.github.webrtc-sdk y [ZXing Core](https://github.com/zxing/zxing) 3.5.3 ([Apache 2.0](ZXing-LICENSE.txt)) para el QR, verifica sus hashes SHA-256 y firma la APK de desarrollo en la carpeta ignorada .build. Conserva el almacén de firma local para poder actualizar una instalación de prueba. No lo publiques. Para distribución se requiere una firma de producción, revisar las licencias y ofrecer el código fuente correspondiente.

### Compilar el cliente de Windows integrado

Además del SDK de Android necesitas Rust 1.94 o posterior, el destino `aarch64-linux-android`, Python 3 y el NDK r27d para Mac o Linux. Configura `ANDROID_NDK_HOME` con la ruta al NDK. El script `android/build.sh` compila la biblioteca y empaqueta sus avisos de licencia.
