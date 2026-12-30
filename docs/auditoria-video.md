# Kiwy Remote · Revisión del contrato de video

## Alcance y responsables

En la rama local `refactor/kiwy-independencia-macos`, el cambio `532cf11` contiene la primera implementación de 90 y 120 fps que hizo Codex. El ciclo delegado comienza sobre ese cambio. Hydrogen trabajó mediante AGY CLI. Opus 5.6 trabajó mediante Claude CLI porque el catálogo de AGY ofrecía Opus 5.5. Las copias de trabajo se limitaron a los archivos necesarios para la revisión.

## Informes recibidos antes de programar

| Autor | Evidencia de su revisión | Criterio de aceptación |
| --- | --- | --- |
| Opus 5.6 | En Swift, tras un rechazo del cambio de fps, editar solo el tamaño podía guardar el límite temporal. | Mantener la preferencia de fluidez si se confirmó el cambio del tamaño. |
| Opus 5.6 | La Mac podía sustituir la captura mientras había una actualización de calidad en curso y descartar solicitudes durante la transición. | Serializar las operaciones, conservar la última solicitud válida y mantener las restricciones de control de una ventana. |
| Hydrogen | En Android, al vencer el plazo con un límite nuevo, el reintento podía reemplazar la última elección manual por la guardada anteriormente. | Reintentar con el nuevo máximo, descartar confirmaciones anteriores y guardar solo tras una respuesta válida. |
| Hydrogen | El contador de solicitudes avanzaba antes de saber si el envío había funcionado. | Un envío fallido conserva el contador anterior. |
| Ambos | Las decisiones de capacidades y el estado de solicitudes estaban unidos a la interfaz y al transporte. | Comprobar las mismas reglas en Swift y Java sin cargar WebRTC ni la interfaz. |

El criterio de versión sigue siendo estricto. Una versión futura desconocida no activa permisos ni extensiones de video. Las decisiones de rol y versión se comprueban además de las condiciones de sesión, pantalla y control vigentes.

## Plan entregado a los agentes

Los informes de Opus y Hydrogen señalan dos problemas compartidos. La interfaz decide cómo negociar una sesión y la preferencia del usuario puede perderse al cambiar el límite. En Mac también pueden solaparse la captura y la selección de ventana.

1. Separar en Swift y Java una política de video de Kiwy que pueda probarse sin la interfaz, el sistema de captura ni WebRTC. Debe participar en el código de producción. Conservar los mensajes existentes y sus campos. Solo sesiones verificadas y los roles correctos pueden aplicar acciones. Usar estrictamente videoV igual a 1 y fpsV igual a 1 para la extensión. Ausencia, 0 y 2 no habilitan la extensión. Mantener el máximo de 60 con videoV igual a 1 sin extensión. Probar la matriz de versiones y los roles con un mismo archivo de casos.
2. Conservar por separado perfil activo y preferencia. Si se rechazó la restauración de 1080@120 y quedó 1080@60, editar solo el tamaño a 720p debe pedir 720@60 y, tras confirmación, recordar 720@120. Al elegir explícitamente 60 se guarda 60. Una adaptación nunca reescribe por sí sola el historial.
3. Si una solicitud manual vence con un cambio de límite, volver a pedir la última elección manual adaptada, conservar su intención de guardar y usar un identificador nuevo. Con 720@120 pendiente, al caer el límite a 60 y vencer el plazo, pedir 720@60. Ignorar la respuesta antigua y guardar 720@120 solo tras la confirmación de la nueva solicitud. Sin otro cambio no crear un bucle de reintentos. Si el envío falla, no adelantar el identificador ni perder la solicitud pendiente previa. Rechazos, perfiles discordantes y respuestas obsoletas nunca guardan preferencias.
4. En Mac, serializar los cambios de captura y calidad. Suspender el control remoto inmediatamente como antes, esperar la aplicación en curso y conservar solo la solicitud más reciente durante la transición. Revalidar identidad de sesión, cancelación, límites, rol, permisos de control y disponibilidad del destino antes de continuar. Una ventana sigue siendo de solo imagen. No dejar una espera ilimitada que impida detener la sesión.
5. Hydrogen ejecuta Android y escribe la matriz compartida. Opus 5.6 implementa la parte Swift y prepara pruebas para la matriz. Codex revisa ambos parches, valida la integración, compila Mac y las fuentes Java, ejecuta las pruebas positivas y negativas, verifica el inventario y devuelve fallos al autor. Sin compilar Windows, desplegar servicios, cambiar identidades ni publicar.

## Resultado de la auditoría final de Codex

**Integrado localmente en `ea01691`.** Antes de integrar, comparé las entregas con la base. Compilé las reglas de Swift y Java por separado, revisé cómo se invocan desde la sesión real y comprobé los cambios de control, la cancelación y la persistencia. El código integrado coincide con los archivos entregados por cada agente.

| Comprobación | Resultado |
| --- | --- |
| Versiones, verificación y rol | Ambos pasaron los 24 casos que entregó Hydrogen. En una copia de prueba verifiqué la salida esperada de esos 24 y amplié la matriz a 64 combinaciones. Ambas implementaciones pasaron las 64. |
| Regresión tras rechazar 120 fps | La primera entrega de Android guardaba 60 al modificar solo la resolución. Devolví el caso a Hydrogen. La segunda entrega conserva 120 como preferencia y envía 60 hasta que pueda recuperar 120. En ambos clientes elegir 60 expresamente sí guarda 60. |
| Solicitudes simultáneas en Mac | Con una modificación en curso, se conservaron los últimos ajustes, la ventana quedó sin control remoto y detener la sesión canceló la espera. Si la captura no responde en diez segundos durante un cambio de vista, Kiwy cierra la sesión. |
| Integración | Mac compiló en Debug y Release. El script del visor registró 39 comprobaciones aprobadas más la prueba del lector de versiones. La prueba de identidad en Secure Enclave se omitió al estar bloqueada la Mac. En Android compilaron las fuentes Java y pasaron los 16 programas de prueba. |
| Fluidez en laboratorio | En la ejecución final, ocho muestras de recepción WebRTC marcaron entre 119 y 120 fps con dos pares en el mismo proceso y cuadros sintéticos de 320 × 180. La medición excluye una pantalla de 120 Hz, la red entre dispositivos y el teléfono físico. |

Para repetir el diagnóstico sintético en Mac con las dependencias disponibles, usar `KIWY_VIDEO_PROBE=1 bash macos/Tests/test-viewer.sh`. Los casos de Android se ejecutan con `bash android/tests/run.sh`.

**Pendiente.** Medir ambos sentidos con el F7 Ultra. Separar el resto de mensajes de sesión y acceso antes de sustituir el transporte heredado de la red privada. La revisión se limita al video directo por ID y QR. No se compiló Windows, ni se instaló o publicó una actualización.
