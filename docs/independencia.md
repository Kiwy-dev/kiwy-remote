# Kiwy Remote · Plan de independencia y auditoría

**Corte del 29 de diciembre de 2026** · Rama local `refactor/kiwy-independencia-macos` · Base `674b41c` · Revisión funcional `d9347bb`

## Qué probar primero

La [auditoría del motor y la latencia](auditoria-motor.md) separa los resultados del canal directo, la red privada y el emulador Android. En la rama local, comparar primero **Automático** con **720p a 60 fps** en Mac y Android. Si ya fijaste 24 o 30 fps para ese equipo, el límite se respeta. Los cambios siguen sin publicarse.

Con ambas versiones nuevas, inicia un archivo y comparte la pantalla cuando ya avance la copia. Prueba también el orden inverso. Detén el video y verifica que el archivo termine, luego cancela otro archivo y comprueba que el visor siga abierto. En Android como anfitrión usa **Volver a archivos**. Consulta la [auditoría de pantalla y archivos](auditoria-concurrencia.md) para ver los resultados y la comparación con TailRemote.

En una conexión por ID o QR directo, el equipo que ve la pantalla elige los límites de video. En la Mac se usa **Calidad** sobre la imagen. En Android se abre el panel lateral y se eligen **Resolución** y **Fluidez**. Ambos extremos deben anunciar compatibilidad. Una versión anterior sigue con sus valores habituales.

| Uso | Resolución de partida | Límite sugerido |
| --- | --- | --- |
| Probar la Mac y el F7 Ultra en ambos sentidos | 720p | 30 fps |
| Red inestable o móvil caliente | 480p | 15 o 24 fps |
| Leer texto con buena conexión | 1080p | 30 fps |
| Comparar desplazamiento en una red rápida | 720p | 60 fps |
| Dos pantallas de alta frecuencia y buena conexión | 720p | 90 o 120 fps |

**Cómo se calcula el límite.** El visor ofrece los valores que caben dentro del máximo común a los dos equipos. Las opciones manuales son 15, 24, 30, 60, 90 y 120 fps. El ID de un equipo conserva su preferencia después de una confirmación válida. Si un límite temporal impide usarla, Kiwy baja la tasa durante la sesión y vuelve a probar cuando recupera la capacidad. Seleccionar otra resolución conserva la tasa preferida. Elegir otra tasa explícitamente reemplaza la anterior.

En Mac se consulta el monitor elegido y el que contiene el visor. Para una ventana compartida que puede moverse entre monitores se toma el límite más bajo de los conectados. El [intervalo de captura de ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration/minimumframeinterval) establece un máximo. En Android se consulta [la frecuencia del panel](https://developer.android.com/reference/android/view/Display#getRefreshRate()) y desde Android 12 se consideran las [frecuencias alternativas sin interrupción](https://developer.android.com/reference/android/view/Display.Mode#getAlternativeRefreshRates()). Android decide qué frecuencia usa. Las versiones que permiten ajustar el video pero carecen de la extensión de alta frecuencia conservan un tope de 60 fps. En un equipo sin negociación de video, los controles permanecen ocultos.

La resolución es un máximo. Kiwy conserva las proporciones, admite orientación vertical y evita agrandar la fuente. **Automático** en resolución mantiene los límites previos de cada anfitrión. En frecuencia usa hasta 60 fps desde Mac y Android. Antes los máximos automáticos eran 24 y 30 fps, respectivamente. WebRTC puede entregar menos cuadros según la carga y la red. La pantalla física conserva sus Hz y resolución. El nuevo control cubre el canal directo que usan los ID y el intercambio de QR, sin modificar RDP, el visor de red privada ni la asistencia independiente con servidor.

Un QR manual de un solo uso carece de identidad reutilizable y conserva la decisión durante la sesión. El ajuste no concede confianza, acceso ni control. El anfitrión conserva la elección de ventana o monitor.

## Plan de codificación

| Fase | Cambio en el código | Condición para avanzar |
| --- | --- | --- |
| 0 · Inventario realizado | Comparar cada revisión con TailRemote 2.1.0 mediante `scripts/tailremote-inventory.py`. Distinguir bibliotecas de terceros, pruebas y lógica del producto. | Repetir la comparación con la misma base antes de retirar cada componente. |
| 1 · Actualizaciones y ayuda realizadas en local | Aislar `KiwyReleaseFeed` del anfitrión, retirar el instalador heredado de Mac, ofrecer verificación local y separar la ayuda de Kiwy. | Compilar, comprobar compatibilidad HTTP, probar selección de versión y detectar descargas alteradas. Completar XCTest antes de publicar. |
| 2 · Video medido en laboratorio | Aplicar el perfil por dispositivo a `KiwyShareSource` y `ShareMedia`. Registrar en la prueba física los indicadores de `KiwyPairMedia` y `PairingViewer`. | Medir ambos sentidos con el F7 Ultra. Repetir con una versión anterior y durante una transferencia. |
| 3 · Video y permisos por ID separados en parte | Swift y Java comparten casos de video, aceptación, apertura, verificación e historial. Mac conserva bajas pendientes y Android revisa el desbloqueo. | Probar en la Mac y el F7 Ultra la reanudación por ID fijo, el ID temporal y la baja en vivo. Separar el rechazo de una nueva pantalla durante un envío de archivos sin interrumpir la transferencia. |
| 3.1 · Pantalla y archivos en paralelo | Negociación independiente y cierre por pantalla en Mac y Android. Se conservaron las reglas del NIP, el control y la aceptación local. | Validado con dos extremos nativos y un emulador. Falta probar la versión del teléfono en el F7 Ultra y el cambio de red. |
| 4 · Motor Kiwy en laboratorio | Adaptador propio de WebRTC y H.264 en Mac. Comparación con TailRTC en la misma máquina. Ajustes de latencia en Mac, Android y el código de asistencia de Windows. | Repetir con equipos físicos, pérdida y cambios de red. Probar audio, fotogramas clave, reconexión y consumo antes de sustituir TailRTC. |
| 5 · Hacer opcional el directorio de red privada | Separar el descubrimiento de `TailscalePortal` y `TSAccess` de la identidad, autorización y transporte. Evaluar un directorio Kiwy para los dispositivos que opten por aparecer. | El ID y QR funcionan sin Tailscale. Descubrir un dispositivo nunca lo autoriza. El ID sigue necesitando coordinación para encontrarse por Internet. |
| 6 · Completar la sustitución | Migrar captura, entrada y visor web por módulos. En Windows, revisar `Updater.cpp`, `UpdaterApply.cpp` y `VirtualDisplayPackage.cpp` antes de retirar componentes. | Compilar Windows cuando se autorice. Verificar interoperabilidad y procedencia archivo por archivo antes de retirar atribuciones o plantear una licencia distinta. |

**Orden de trabajo por fase.** Separar los cambios de protocolo, interfaz e infraestructura en commits reversibles. Revisar dependencias y pruebas con Hydrogen, reservar para Opus los cambios de consentimiento, compatibilidad y estado concurrente. Comunicar cada limitación antes de corregirla. Si retrocede una prueba, volver a la implementación anterior de ese módulo sin borrar identidades, NIP ni historial.

## Qué explica la lentitud y cómo aislarla

La ruta por ID o QR usa WebRTC en `KiwyPairMedia`, `KiwyShareSource`, `PairingViewer` y `ShareMedia`. El anfitrión heredado de la red privada usa otra ruta con TailRTC. Reemplazar ese motor por sí solo no resuelve el problema observado en la primera ruta.

- **Mac hacia Android.** La captura previa tenía un máximo fijo de 24 fps. Un intervalo de unos 42 ms entre cuadros limita la fluidez del movimiento. Ese intervalo no mide el retraso de extremo a extremo.
- **Android hacia Mac.** En el artefacto WebRTC 150.7871.10 usado por la app, `ScreenCapturerAndroid` ignora el tercer argumento de los métodos de captura y cambio de formato. Se aplica el límite en `VideoSource.adaptOutputFormat` antes de codificar. El teléfono aún puede producir más cuadros durante la captura inicial.
- **Interacción.** Al arrastrar sobre la pantalla de Android desde Mac, el gesto se ejecuta al soltar. Comparar también una animación del teléfono sin tocar el mouse. La implementación conserva esta regla de gestos.
- **Visor de Mac.** En la biblioteca WebRTC de esta Mac, la vista Metal recién creada tenía un objetivo de dibujo de 30 fps. Kiwy ahora lo ajusta a la pantalla y al perfil recibido. La pantalla disponible durante la auditoría indicó 60 Hz.
- **Incertidumbre.** No hubo un F7 Ultra conectado para registrar una sesión real. Sigue pendiente distinguir saturación de captura, codificación, red y decodificación.

### Prueba física propuesta

1. Con la misma red y el mismo contenido, alternar qué dispositivo transmite. Comparar Automático, 720p a 30 fps y 720p a 60 fps. Añadir 90 y 120 solo si los dos dispositivos lo permiten. Repetir cada combinación tres veces durante 60 segundos con desplazamiento continuo y una pausa.
2. Consultar el panel lateral de Android o **Guía de gestos** en Mac. Anotar fps, ida y vuelta, variación de llegada de paquetes y el incremento del contador de cuadros descartados. Los contadores aparecen si WebRTC los proporciona. Una imagen quieta puede generar pocos cuadros.
3. Para medir retraso visible, filmar ambas pantallas juntas mostrando el mismo contador en movimiento. Comparar la mediana y el percentil 95 de la diferencia. Medir por separado el tiempo hasta el primer cuadro, CPU, memoria y temperatura. Evitar registrar contenido personal, nombres, códigos o IP.
4. Repetir con rotación, cambio de ventana, suspensión y reconexión. Comprobar que el perfil reaparece en el mismo equipo y que otro equipo conserva sus valores. Mantener el perfil automático por defecto hasta contar con resultados físicos.

## Auditoría de la primera entrega

**Dependencias.** Se compararon rutas y contenidos de Git con el [origen de TailRemote 2.1.0](https://github.com/LewisOrton/tailremote/tree/4c511b389190096b0a943c106c6f22b931cf3366). El inventario incluye código y pruebas de las extensiones seleccionadas. Excluye binarios, licencias, documentos y archivos sin esas extensiones. Las cifras no miden autoría ni avance porcentual. Un archivo modificado puede conservar fragmentos del original.

| Revisión | Archivos | Idénticos | Misma ruta con cambios | Sin coincidencia directa |
| --- | ---: | ---: | ---: | ---: |
| Base 674b41c | 469 | 214 | 55 | 200 |
| Base de la revisión 532cf11 | 469 | 209 | 56 | 204 |
| Video ea01691 | 473 | 209 | 56 | 208 |
| Sesiones y permisos 50e2970 | 477 | 209 | 56 | 212 |
| Pantalla y archivos 9af42db | 479 | 209 | 56 | 214 |
| Motor d9347bb | 482 | 208 | 57 | 217 |

Las mayores coincidencias de interés son **22 de 22** archivos de `tailrtc/src`, **65 de 83** en `windows/host` y **35 de 63** en `macos/Sources`. También hay archivos de terceros compartidos. Se conservan la licencia AGPL y los avisos de terceros. La meta es controlar el producto y su operación manteniendo bibliotecas estándar de WebRTC, cifrado y códecs. Sigue pendiente la revisión de procedencia de cualquier componente que se quiera relicenciar.

| Hallazgo | Acción y evidencia |
| --- | --- |
| Mac seguía incluyendo código del instalador original, desactivado para Kiwy. | `200f24a` retira el instalador y separa el lector de versiones de GitHub. Se corrigió el aviso de uso de WebRTC en ejecución. No se observó actividad del instalador antiguo. |
| La lista de versiones podía quedar truncada. | Se comprueban hasta diez páginas de cien resultados. Si aún faltan páginas, se informa que la lista está incompleta. Se incluyen versiones preliminares identificadas como tales. |
| El diagnóstico hacía referencia a la guía externa e incluía datos de contexto innecesarios. | `09563d6` y `05219fa` retiran esas referencias y la inclusión directa de la URL de la página y el nombre del equipo en la ayuda web. Los errores libres aún requieren revisión antes de compartirlos. |
| Verificación manual del DMG y resultado ambiguo del comando. | `41d1143` permite elegir un DMG y comparar tamaño y SHA-256 localmente. El DMG de Mac 0.8.6 coincidió. La comprobación es opcional y no acredita por sí sola la firma del editor. El comando `kiwy-remote update` da instrucciones y sale con código 1, sin instalar. |
| El verificador retenía memoria temporal. | `1e00d5a` libera temporales por bloque. En tres ejecuciones por variante con un archivo sintético de 256 MiB, la mediana de memoria residente máxima del comprobador aislado bajó de 262 a 6 MiB. Esta medición excluye el video. |
| La sesión carecía de selección de calidad por equipo. | `43e860c` negocia `videoV=1`. Sólo un visor verificado envía `videoConfig`. El anfitrión valida los límites y confirma con `videoResult`. Se descartan confirmaciones anteriores y se conserva el último reintento cuando la Mac sigue aplicando un cambio. Con `5efa30e`, si falla el cambio, el visor muestra el perfil activo y conserva la preferencia anterior. |

### Ejecución delegada y auditoría

El cambio `532cf11` incorporó los perfiles de alta frecuencia. La siguiente revisión separó las decisiones de la sesión de video en `DirectVideoPolicy.swift` y `DirectVideoPolicy.java`. El archivo `tests/direct/video-capabilities.txt` permite comparar la versión, la verificación y el rol. La ampliación a 120 exige `videoV=1` y `fpsV=1` en el intercambio entre pares verificados. En una transición de pantalla en Mac, si la aplicación de la calidad anterior no responde en 10 segundos, la sesión se cierra.

Los informes de los agentes y las pruebas independientes se detallan en la [auditoría del contrato de video](auditoria-video.md). El motor de la red privada sigue activo. El registro de transporte del anfitrión Mac aún usa `TailRTCBackend` por defecto. Esta etapa no modifica el motor de la red privada, la aplicación instalada, el servicio de conexión ni la publicación.

### Sesiones y permisos

En `50e2970`, Hydrogen y Opus 5.6 implementaron la política de sesiones por ID tras la auditoría inicial. La [auditoría de sesiones y permisos](auditoria-sesiones.md) explica los cambios que devolví para corregir, la comprobación de las 128 combinaciones y la prueba de reinicio. Los permisos del sistema siguen separados. La revisión siguiente resolvió la concurrencia entre pantalla y archivos. Sigue pendiente la prueba física.

### Pantalla y archivos

En `9af42db`, la conexión directa permite detener la pantalla sin perder una transferencia autorizada. Para la ruta de red privada, las pruebas locales con el motor compartido dieron 59.9 fps en Kiwy y 60.0 fps en TailRemote. Los resultados por ID y QR se midieron por separado. La [auditoría de concurrencia](auditoria-concurrencia.md) detalla la metodología y las limitaciones.

### Motor de video

`ae16fff` reduce la espera en Mac y Android. `2f394d1` ajusta la asistencia web de Windows y `d9347bb` deja KiwyRTC aislado del producto. La prueba directa de dos extremos locales pasó de 21.9 a 9.6 ms por cuadro. Para red privada se conserva TailRTC en la app. Consultar [mediciones y limitaciones](auditoria-motor.md).

### Límites de la validación anterior al motor

- macOS compiló en Debug y Release con dependencias locales. El script del visor registró 47 comprobaciones aprobadas y la prueba del lector de versiones. Se usaron dos pares WebRTC locales con video sintético. La prueba de identidad en Secure Enclave pasó en la ejecución final con la Mac desbloqueada. En la primera etapa, en el ejecutable de prueba del anfitrión, la consulta HTTP de actualización devolvió 200 local y 403 remoto. Ambos intentos de instalación devolvieron 409. La ejecución completa de `swift test` quedó bloqueada por el entorno de Command Line Tools y varias entradas `@main` en las pruebas de respaldo sin XCTest.
- Android se verificó compilando las fuentes Java con las dependencias de la app y ejecutando 18 programas de prueba. Falta una prueba física cruzada, incluido el cambio de orientación. La transmisión a 120 fps es un límite solicitado, sin garantía de rendimiento.
- En la primera etapa pasaron las 99 pruebas web y la comprobación en navegador. La revisión con Hydrogen mediante AGY CLI y con Opus 5.6 mediante Claude CLI cubrió fragmentos de código. Opus 5.6 no figuraba en el catálogo de AGY disponible.
- No se generó un instalador nuevo ni se modificó la copia instalada, el servidor o una publicación. En esa fase Windows quedó sin cambios ni compilación. En la fase 4 cambió el JavaScript y se mantuvo Windows sin compilar. El flujo de Windows puede ejecutarse si se integra el cambio web en `main`, por lo que ese commit permanece separado.

Para repetir el inventario desde la raíz, ejecutar `python3 scripts/tailremote-inventory.py /ruta/al/repositorio-con-tailremote --ref HEAD`. Para la comparación inicial usar `--ref 674b41c`. El script sólo lee instantáneas de Git y escribe CSV en la salida estándar.
