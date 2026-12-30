# Pantalla y archivos en la misma conexión

**Kiwy Remote · revisión local 9af42db · 29 de diciembre de 2026**

## Cómo usarlo

Con las dos versiones nuevas, inicia una sesión por ID o por QR directo. Puedes compartir primero la pantalla o comenzar por un archivo. Si hay una solicitud de archivo pendiente, resuélvela antes de cambiar la vista. Se puede detener la pantalla y seguir con el archivo, cancelar el archivo y seguir con la pantalla, o cerrar la conexión para terminar ambos.

- **Mac como anfitrión.** Elige una pantalla o una ventana y cambia la fuente durante el envío. Al revisar un archivo o abrir un selector local se pausa la interacción remota. Se mantiene la retirada del control si se revoca durante esa pausa. Una ventana se comparte en modo de solo imagen.
- **Android como visor.** Abre el panel y toca **Enviar archivos**. Después del selector volverás al video. Puedes ver el progreso y cancelar el envío. Si la Mac no reconoce al remitente como equipo de confianza, exige el NIP de esa Mac y la aceptación local. La confianza no decide el destino de los archivos.
- **Android como anfitrión.** Autoriza la captura en Android y toca **Volver a archivos**. Mantén Kiwy visible para recibir la oferta. Si el remitente se adelanta y el panel todavía no está activo, debe repetir el envío. Android puede ocultar la imagen de ventanas protegidas mientras compartes la pantalla.

El selector del sistema puede cubrir la imagen mientras eliges un archivo. Sigue habiendo una sola transferencia activa en Android. Si el otro equipo usa una versión anterior se mantienen los límites anteriores. Windows queda sin cambios y sin compilación.

## Hallazgos, plan y revisión

En la base `44a332f`, Hydrogen auditó Android con AGY CLI y Opus 5.6 revisó Swift con Claude CLI. Tras recibir sus informes, definí un contrato de compatibilidad y encargué a cada uno la implementación de su plataforma en una copia aislada. Revisé los cambios, devolví los problemas detectados y validé los archivos antes de integrarlos.

| Problema observado | Cambio comprobado |
| --- | --- |
| Android cerraba la conexión al llegar una oferta de pantalla durante una copia. Con el visor abierto rechazaba archivos entrantes. | Separar los estados de pantalla, selector y transferencia. Una invitación incompatible con una decisión local se rechaza sin cancelar la copia autorizada. |
| En Mac, el indicador de archivo ocupado bloqueaba compartir o cambiar la fuente. Un lote aprobado podía perder la siguiente parte durante la negociación. | Comprobar las decisiones pendientes y permitir la continuación solo si coinciden identificador, nombre, tamaño y orden de los archivos seleccionados. |
| El rechazo de la pantalla o la espera agotada podía terminar la sesión. | Dar un identificador a cada oferta, esperar su respuesta y detener solo esa pantalla. Ignorar respuestas o cierres tardíos asociados con la vista anterior. |
| En la primera revisión de Android se quedaban ocultos los controles al detener la pantalla. Había un desfase al aceptar el destino de descarga. | Restaurar la página vigente, mostrar acciones cuando el destino ya está abierto y descartar botones o tareas de un archivo anterior. |
| Al enviar desde el visor a una Mac anterior, volver al video de inmediato podía impedir la confirmación del NIP. | Mantener la página de envío anterior hasta que termine la operación si no se negoció la función nueva. |

**Compatibilidad.** Los dos equipos deben verificar la sesión y anunciar `parallelV = 1` en el primer `ok` junto con la transmisión de archivos v2. La capacidad habilita mensajes de pantalla con un identificador propio, incluido `screenEnd`. La aceptación del archivo, la confianza, el permiso de captura y el control siguen siendo decisiones independientes. Una pérdida del canal de datos, la revocación de la sesión o el cierre completo interrumpen ambas operaciones.

## Pruebas de funcionamiento

- **Mac.** Compilaciones Debug y Release locales, comprobación del visor Swift y compilación del ejecutable de interoperabilidad. El script del visor registró 47 resultados PASS y pasó la prueba del lector de versiones. Cubrió lotes y archivos en ambos sentidos, cambio de fuente, cancelación, retirada de control, fallo de captura, mensajes tardíos y compatibilidad anterior.
- **Android.** Compilación Java contra Android 35 y 18 programas de prueba con aserciones. Las seis pruebas locales de señalización también pasaron. No se modificó el servicio en producción.
- **Mac y emulador Android.** Sesiones por ID con identidades sintéticas y señalización local. Se comprobaron 32 MiB de Mac a Android con pantalla activa, 128 MiB iniciando pantalla durante la descarga y 32 MiB del visor Android a la Mac. Se verificaron el resumen de integridad y la continuidad de la sesión tras detener el video. El emulador también fue anfitrión con el permiso de captura del sistema, volvió a archivos y recibió 32 MiB sin cerrar la pantalla. Las pruebas usaron video de prueba en Mac y una instalación de Android aislada. El registro de fotogramas del emulador sirve para verificar continuidad, no para estimar el rendimiento del teléfono.
- **NIP y compatibilidad.** Se repitió el envío de 32 MiB desde el visor Android sin confianza, primero simulando una Mac sin la capacidad nueva y luego con ella activa. En ambos casos se introdujo un NIP efímero de prueba, la Mac ofreció aceptar el archivo, se comprobó su integridad y la pantalla continuó activa. No se usaron credenciales personales.

En un intento inicial sin respuesta del servidor STUN de prueba se perdió la conexión al abrir el visor. No se pudo aislar la causa de ese corte. Los recorridos completos se hicieron con STUN local operativo. La separación de pantalla y archivos requiere que el enlace de datos siga conectado.

## Kiwy Remote y TailRemote en la ruta común

Se tomó como referencia TailRemote `4c511b3` y Kiwy `44a332f`. Verifiqué que los cambios hasta `9af42db` dejaron intactos `macos/Sources`, `tailrtc` y `shared`, que intervienen en esta medición.

| Motor en Mac | Video decodificado | Captura a receptor, p50 | p95 | Descargas con video |
| --- | ---: | ---: | ---: | ---: |
| Kiwy Remote | 59.89 fps | 6.35 ms | 10.02 ms | 828.01 MiB/s |
| TailRemote | 59.99 fps | 6.51 ms | 10.23 ms | 837.71 MiB/s |

La diferencia fue de unos 0.1 fps y 1.16 % menos velocidad de descarga en Kiwy. Los resultados se superponen entre rondas. Con esta carga no hay un ganador claro. El código de transporte que comparten ayuda a explicar que rindan de forma parecida.

**Método.** Se compilaron copias aisladas en Release, con un punto de entrada de medición que usa el motor TailRTC, el servidor HTTP de cada versión y un receptor de prueba. Se utilizó H.264 a 1280 × 720, objetivo de 60 fps, máximo de 25 Mb/s, imagen sintética de baja complejidad y sin audio. Tráfico interno de la Mac con el perfil de red local limpia. Tras 24 cuadros de calentamiento, se descargaron 20 archivos de 32 MiB por ronda, con una solicitud cada 200 ms. Cuatro rondas por programa alternando el orden. Se verificó el contenido completo de cada respuesta.

Los fps y percentiles son las medianas de las cuatro rondas. La velocidad es la mediana de las 80 descargas, calculada por archivo mientras circulaban sus datos. El CSV también incluye la prueba HTTP aislada de diez descargas por ronda. La recepción en memoria, la caché del sistema y la ausencia de enlaces físicos hacen que estas cifras sean muy superiores a las esperables por Wi-Fi. El tiempo hasta el receptor no incluye el dibujo de la pantalla ni representa el retardo al tocar el teléfono.

## Kiwy por ID o QR directo

Se probaron dos extremos WebRTC nativos en la misma Mac, con paquetes de archivo reales, control concedido sobre una fuente sintética y captura de prueba a 1280 × 720 con objetivo de 60 fps. Se excluyeron la preparación del archivo y el emparejamiento. El intervalo empieza al aceptar el archivo y termina al confirmar el guardado. Se compararon los 128 MiB recibidos byte a byte. La ruta de Kiwy por ID y QR tiene sus propias reglas y confirmaciones, así que sus cifras se comparan entre revisiones de Kiwy.

Se hicieron seis rondas con el orden de las variantes rotado, tres por sentido. La tabla muestra las medianas por escenario. Las dos revisiones compartieron los mismos generadores y puntos de medición. El caso anterior de archivo primero se reprodujo por separado una vez.

| Orden | Kiwy anterior, MiB/s | Kiwy nuevo, MiB/s | Video durante la copia |
| --- | ---: | ---: | --- |
| Solo archivo | 59.35 | 58.92 | Sin video |
| Primero pantalla | 55.26 | 55.37 | 60.2 fps antes y 60.5 fps ahora |
| Primero archivo | No se iniciaba el video | 53.95 | Primer cuadro en 438 ms desde la petición de pantalla |

Con la pantalla ya activa, el archivo se transfirió un 0.2 % más rápido que en la revisión anterior. En la revisión nueva, compartir video redujo la velocidad de transferencia un 6.0 % frente a enviar solo el archivo. El mayor intervalo observado entre cuadros consecutivos durante estas seis copias con video iniciado fue de 18 ms. Los promedios de fps por sí solos pueden ocultar pausas breves.

Al abrir la pantalla durante la copia, la revisión anterior entregó cero cuadros. En la nueva llegaron al menos 117 cuadros durante cada una de las seis transferencias y el control siguió concedido al terminar. La aceptación fue inmediata y automatizada. Los fps de arranque del CSV pueden superar el objetivo por la llegada agrupada de los primeros cuadros.

## Qué queda por validar

Las mediciones reflejan esta Mac y contenido sintético. No permiten deducir el rendimiento del F7 Ultra, una VPN, Internet o una red saturada. Para validar el uso diario, repetir en ambas direcciones con el mismo archivo y un desplazamiento continuo a 720p y 60 fps. Observar la imagen antes, durante y después de la copia, alternar ventana y monitor y revocar el control mientras se muestra el selector de destino. Comprobar que al cancelar cada operación la otra siga funcionando.

Quedan pendientes la prueba física y la integración de Windows. Esta revisión es local. No se instaló ni publicó una versión nueva, y no cambió el servidor.
