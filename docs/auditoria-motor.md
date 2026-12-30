# Kiwy Remote · Latencia y motor de video

29 de diciembre de 2026 · Rama local `refactor/kiwy-independencia-macos` · Revisión `d9347bb`

**Decisión.** Conservar WebRTC y reducir la espera del video en la conexión directa. La mediana en la Mac de prueba pasó de **21.9 a 9.6 ms** por cuadro. En la red privada se conserva TailRTC. Con retardo simulado el nuevo motor aún tardó 1.9 ms más por cuadro y consumió más CPU.

El ID y el QR directo comparten el motor de video. La forma de encontrar al equipo puede cambiar y la ruta de los paquetes también puede variar. La asistencia web de Windows y el anfitrión de red privada tienen implementaciones distintas. Estas pruebas locales aíslan parte del retraso y dejan fuera el Wi-Fi del usuario, la captura física, la pantalla y la respuesta al toque.

## Cambios y fundamento

- **WebRTC.** Se pide reproducir con una espera de 0 a 40 ms mediante la [extensión de reproducción RTP](https://webrtc.googlesource.com/src/+/refs/heads/main/docs/native-code/rtp-hdrext/playout-delay/README.md). Es una preferencia experimental. Con variación alta puede haber más saltos. Las opciones internas del [emisor](https://webrtc.googlesource.com/src/+/refs/heads/main/modules/rtp_rtcp/source/rtp_sender_video.cc) y el [receptor](https://webrtc.googlesource.com/src/+/refs/heads/main/video/rtp_video_stream_receiver2.cc) requieren nueva validación al actualizar el SDK. Se conservan los permisos, el cifrado, los códigos y el formato de negociación.
- **macOS · `ae16fff`.** Automático sube de 24 a 60 fps. Si un cuadro se está entregando, se conserva solo el más nuevo pendiente. Al cerrar o invalidar se descartan los pendientes y se espera la entrega en curso. Se reduce la [cola de ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration/queuedepth) de cuatro a tres. Es capacidad de la cola, sin retraso fijo por cuadro. El ajuste de envío se aplica una vez al inicializar WebRTC 158. La API global está marcada como obsoleta y la fábrica de este paquete carece de un ajuste equivalente público.
- **Android · `ae16fff`.** Automático sube de 30 a 60 fps. Se ajustan por separado las fábricas de envío y recepción de asistencia de video en WebRTC 150.7871.10. Se mantiene el límite de cuadros con `adaptOutputFormat` porque [ScreenCapturerAndroid ignora la frecuencia solicitada](https://webrtc.googlesource.com/src/+/refs/heads/main/sdk/android/api/org/webrtc/ScreenCapturerAndroid.java). Los perfiles manuales de Mac y Android, incluidos 90 y 120 fps cuando se negocian, siguen vigentes. La pantalla física conserva su configuración.
- **Windows · `2f394d1`.** La asistencia web solicita 60 fps como preferencia y el menor tiempo de espera mediante [jitterBufferTarget](https://developer.mozilla.org/en-US/docs/Web/API/RTCRtpReceiver/jitterBufferTarget) cuando el receptor lo admite. Si falta o falla, continúa con el comportamiento del navegador. El codificador nativo ya pedía [baja latencia](https://learn.microsoft.com/en-us/windows/win32/medfound/codecapi-avlowlatencymode) y cero cuadros B. Quedó intacto. Windows sigue sin compilar.
- **Laboratorio · `d9347bb`.** Se compararon el codificador del SDK y uno propio para NV12 a 1280 × 720 con [VideoToolbox de baja latencia](https://developer.apple.com/videos/play/wwdc2021/10158/), aceleración de hardware y sin reordenamiento de cuadros. KiwyRTC solo se habilita en pruebas locales con `KIWY_RTC_LAB` y fuera de la compilación de entrega.

## 1. Canal directo de Mac a Mac

16 corridas en una Mac M4. Dos extremos WebRTC con intercambio de invitación sin STUN, huella verificada, entrada simulada y video sintético de 1280 × 720 en movimiento. Cuatro repeticiones por combinación, alternando el orden. La referencia fue `f2e2976`. La copia de 32 MiB viajó del visor al anfitrión dentro de una sesión de al menos cuatro segundos. Se confirmó todo el contenido, además de la continuidad del video y el control.

| Configuración | FPS | Cuadro p50 / p95, ms | Edad p50 / p95, ms | Copia MiB/s | CPU proceso |
| --- | ---: | ---: | ---: | ---: | ---: |
| Anterior | 24.0 | 21.9 / 23.8 | 42.5 / 61.5 | — | 11.2 % |
| Optimizada | 60.2 | 9.6 / 10.4 | 17.5 / 26.0 | — | 16.2 % |
| Anterior con copia | 23.9 | 21.6 / 23.7 | 40.8 / 61.1 | 55.6 | 24.9 % |
| Optimizada con copia | 60.2 | 9.6 / 10.3 | 16.8 / 25.8 | 55.7 | 30.9 % |

**Cuadro** mide desde la entrega de cada cuadro marcado a la canalización de video hasta su llegada decodificada al visor. **Edad** mide cuánto tiempo ha pasado desde la generación del último cuadro decodificado, muestreado cada milisegundo tras los primeros cinco cuadros asociados. Incluye la espera entre imágenes. El p50 es la mediana y el p95 indica el valor por debajo del cual quedó el 95 % de las muestras. Cada celda resume las medianas de los resultados por ronda.

La comparación directa cambia varias cosas a la vez. La captura se simula, por lo que aquí no se mide el efecto de reducir la cola de ScreenCaptureKit. La CPU incluye ambos extremos y el trabajo de prueba, con 100 % por núcleo. La copia terminó antes de acabar el intervalo de observación. La diferencia de 0.1 MiB/s no basta para atribuir una mejora de velocidad.

## 2. Anfitrión de red privada en laboratorio

30 corridas, dos por combinación, en orden inverso en la segunda ronda. H.264, 720p, objetivo de 60 fps y límite de 25 Mb/s. El proxy UDP local añadió 12 ms por trayecto con variación uniforme de ±4 ms y semilla 1234 en el escenario con retardo. Sin pérdidas inducidas. Las cifras son tiempos por cuadro en ms.

| Motor | Local p50 / p95 | Con retardo p50 / p95 | Con copia p50 / p95 | CPU con retardo |
| --- | ---: | ---: | ---: | ---: |
| TailRTC heredado | 10.7 / 11.1 | 23.1 / 24.3 | 10.1 / 10.8 | 13.1 % |
| KiwyRTC con SDK sin ajuste | 21.3 / 22.5 | 48.7 / 61.6 | — | 15.8 % |
| KiwyRTC con SDK y 0–40 ms | 6.7 / 7.1 | 25.0 / 27.4 | 9.4 / 9.8 | 21.4 % |
| KiwyRTC con SDK y 0–100 ms | 9.7 / 10.2 | 25.1 / 27.2 | — | 21.7 % |
| KiwyRTC con codificador propio y 0–40 ms | 7.5 / 11.0 | 26.0 / 27.8 | 10.0 / 11.0 | 23.9 % |
| KiwyRTC con codificador propio y 0–100 ms | 10.3 / 11.0 | 25.9 / 27.8 | — | 23.9 % |

A frecuencia comparable, el ajuste de reproducción redujo la espera media del búfer de 25.8 a 3.1 ms con retardo simulado. El codificador propio no superó al del SDK de forma consistente. Se eligió 0–40 ms por su resultado local. Con variación de red, los dos rangos tuvieron resultados cercanos. Esta muestra es pequeña.

La carga de archivos de este escenario son veinte lecturas locales de 32 MiB por HTTP con verificación de todos los bytes. La cifra de MiB/s refleja el servidor HTTP en la misma Mac. Debe compararse solo entre motores de esta tabla. La primera tabla usa la transferencia directa de Kiwy.

## 3. Android y Windows

Se repitió la prueba de Android en un emulador API 35 ya estabilizado tras una interrupción en el primer arranque. Ocho corridas válidas de cuatro segundos, dos por variante en orden alternado. Dos extremos locales con códecs por software, imágenes sintéticas de 640 × 360 y objetivo de 60 fps. La espera del búfer fue **11.70 ms** sin ajuste, **0.11 ms** al ajustar el emisor, **0.07 ms** en recepción y **0.09 ms** en ambos. Se recibieron entre 59 y 60 fps sin descartes reportados. La referencia mantuvo los mismos fps para aislar el ajuste.

La [estadística de WebRTC](https://www.w3.org/TR/webrtc-stats/#dom-rtcinboundrtpstreamstats-jitterbufferdelay) se calcula con 1000 × demora acumulada / cuadros emitidos por el búfer. Mide una sola etapa. Algunas métricas de procesamiento ya incluyen otras esperas, por lo que sumarlas puede contar dos veces el mismo tiempo.

En Chromium para macOS pasaron cuatro pruebas del JavaScript de asistencia de Windows. Cubrieron solo vista, control y revocación, además del ajuste disponible, ausente y rechazado. Falta medir WebView2 en Windows. No se estimó una mejora en ms para ese sistema.

## 4. Auditoría y siguiente paso

Hydrogen mediante AGY CLI y Opus 5.6 mediante Claude CLI revisaron las rutas antes del plan. Tras el reparto de implementación, se revisaron e integraron los cambios en la rama local. Se validaron las compilaciones de Mac de depuración y distribución local, 49 comprobaciones del visor, 18 programas de prueba de Android, la compilación Java, seis pruebas de señalización y las cuatro pruebas web. El emulador temporal quedó eliminado.

El adaptador y el codificador H.264 también corrieron en una compilación independiente sin enlazar CTailRTC. Se verificaron datos simulados en ambos sentidos, cierre doble, reapertura, cambio de perfil y rechazo de opciones incompatibles. El laboratorio permite únicamente pares locales sobre UDP. Se comprueba el par al conectar, sin vigilancia continua de cambios posteriores. Quedan pendientes audio, HEVC, solicitud explícita de fotogramas clave, cambios reales de red y compatibilidad con otros equipos. El producto conserva TailRTC y sus avisos de licencia.

Para repetir la comparación de red privada en la Mac con las dependencias preparadas, ejecutar `bash macos/Tests/VideoLab/run.sh local delay file`. El script genera un paquete temporal con TailRTC y tres variantes KiwyRTC. Las corridas adicionales de 100 ms, la prueba directa y el emulador se midieron por separado. El CSV adjunto contiene las 54 corridas de comparación, sin las verificaciones adicionales.

**Siguiente medición.** Usar el F7 Ultra y la Mac en ambos sentidos con el mismo contenido, a 720p y 60 fps. Grabar juntos el contador de origen y el visor con una cámara rápida. Repetir con transferencia activa, en Wi-Fi y por otra red. Medir también toque a respuesta, consumo y temperatura. En Android, un gesto ejecutado al soltar el mouse puede sentirse tardío aunque el video sea fluido. Conviene medirlo por separado antes de cambiar el reconocimiento de gestos.
