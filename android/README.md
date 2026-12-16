# Kiwy Remote para Android

Visor nativo para teléfonos ARM64 con Android 9 o posterior. La APK de prueba usa una firma local de desarrollo. La app abre el escritorio con WebRTC sin WebView y solicita la cámara solo al escanear un QR. No requiere permiso de micrófono ni de almacenamiento general.

## Conectar

1. En la Mac inicia Kiwy Remote, con Tailscale conectado. Activa Grabación de pantalla y Accesibilidad para el anfitrión instalado. Una firma local nueva puede requerir volver a autorizar la app.
2. En **Kiwy Remote Visor → Dispositivos vinculados → Vincular dispositivo**, comprueba el nombre y la IP del teléfono de tu cuenta y autorízalo. El QR muestra la dirección privada de la Mac sin credenciales. Retira el acceso desde la misma sección.
3. En el teléfono activa Tailscale con la misma cuenta. En Kiwy Remote toca **Escanear QR** y comprueba el equipo. También puedes pegar su URL HTTPS o escribir su nombre completo MagicDNS. Toca **Continuar con Tailscale**. Si marcas **Recordarme**, la app cifra la cookie con una clave de Android Keystore. El anfitrión la valida durante un máximo de 30 días.
4. **Mis equipos** solo muestra los anfitriones que agregaste desde este teléfono y que siguen visibles para tu cuenta y red. El primer inicio de sesión agrega la Mac. Para agregar otro anfitrión, toca **Agregar** y escanea el QR o introduce su nombre corto en la misma red, su nombre MagicDNS completo o el enlace HTTPS. La app verifica el acceso antes de registrarlo. Usa **★** para ordenarlo como favorito. Un nombre DNS no autoriza el acceso. **⋯ → Quitar de mis equipos** borra la ficha y la cookie local. Puedes revocar una sesión o un dispositivo desde la Mac.
5. **Conectar** abre video H.264 con un objetivo de 30 fps y recibe el audio del sistema por WebRTC cuando el anfitrión lo proporciona. La velocidad real varía con el equipo, el movimiento y la red. Al salir se desconecta el video. La Mac debe permanecer despierta. **Cerrar sesión** invalida el acceso guardado para ese inicio de sesión.

## Calidad de imagen

En **Mis equipos** toca el icono de ajustes arriba a la derecha. **Configuración → Calidad de imagen** guarda la preferencia de este teléfono para las próximas conexiones. Alta es el valor inicial. Si el equipo ya tenía una preferencia, se conserva al actualizar. Durante la sesión, abre la pestaña izquierda para consultar la resolución recibida.

| Modo | Límite de imagen horizontal | Tope de video |
|---|---:|---:|
| Alta | 3840 × 2304 | 40 Mbps |
| Equilibrada | 2560 × 1600 | 16 Mbps |
| Ahorro de datos | 1280 × 800 | 4 Mbps |

La app mantiene las proporciones del escritorio y consulta el decodificador H.264 del teléfono. El tamaño efectivo puede ser menor por los límites del anfitrión, el perfil negociado, la resolución original o el hardware. El bitrate se adapta a la red. Para leer texto con zoom usa Alta. Para una conexión lenta o medida prueba Equilibrada o Ahorro de datos.

## Cursor

En **Configuración → Cursor** toca Dardo, Pluma o Aero para previsualizar el clic y guardar tu elección en el teléfono. Dardo viene seleccionado. El cambio se aplica al abrir el escritorio. Las animaciones distinguen clic, clic derecho, inicio de arrastre y suelta. La punta permanece en las coordenadas del mouse. La app respeta la desactivación de animaciones de Android.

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

En **Configuración → Atajos de la pestaña** elige de uno a seis comandos por sistema. **Guardar** aplica tu selección y **Restablecer** recupera las cuatro tarjetas iniciales de ese sistema. Las tarjetas muestran la combinación del equipo remoto. **Forzar salida** en Mac abre el cuadro de selección de aplicaciones. **Seguridad** en Windows solicita Ctrl + Alt + Supr por el canal de control y requiere el servicio del anfitrión y [compatibilidad con la política de Windows](https://learn.microsoft.com/en-us/windows/win32/api/sas/nf-sas-sendsas). La confirmación del servicio indica que recibió la solicitud. Para abrir el Administrador de tareas directamente usa Ctrl + Mayús + Esc.

[MagicDNS de Tailscale](https://tailscale.com/docs/features/magicdns) permite ubicar un equipo por su nombre dentro de la red. El acceso a Kiwy Remote sigue requiriendo una cuenta y un equipo autorizados.

## Compilar y probar

Se necesita JDK 17, Android SDK 35 y Build Tools 35.0.0. Configura JAVA_HOME y ANDROID_HOME si no están en las rutas de Homebrew del script. Desde la raíz del repositorio ejecuta

```sh
./android/build.sh
./android/tests/run.sh
adb -d install -r android/dist/Kiwy-Remote-Android-arm64.apk
```

El script descarga WebRTC para Android de io.github.webrtc-sdk y [ZXing Core](https://github.com/zxing/zxing) 3.5.3 ([Apache 2.0](ZXing-LICENSE.txt)) para el QR, verifica sus hashes SHA-256 y firma la APK de desarrollo en la carpeta ignorada .build. Conserva el almacén de firma local para poder actualizar una instalación de prueba. No lo publiques. Para distribución se requiere una firma de producción, revisar las licencias y ofrecer el código fuente correspondiente.
