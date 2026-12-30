# Kiwy Remote · Sesiones y permisos

**29 de diciembre de 2026** · Rama local `refactor/kiwy-independencia-macos` · Base `16b8f7e` · Implementación `50e2970`

La recepción por ID en Mac y Android comparte cuatro decisiones que se pueden probar fuera de la interfaz y del motor de video. La app conserva los permisos locales de cada equipo. El trabajo quedó en una rama de desarrollo. No se publicó ni se instaló.

## Auditoría inicial

Hydrogen revisó Android mediante AGY CLI. Opus 5.6 revisó Mac mediante Claude CLI. Ambos recibieron primero una selección del código de la misma revisión para leerla sin editar. Contrasté sus informes con los puntos de entrada de la interfaz y preparé el plan antes de que implementaran los cambios en copias separadas.

| Hallazgo | Decisión |
| --- | --- |
| Mac podía recuperar la confianza anterior al guardar otro cambio después de una baja fallida. | Retirar el permiso en memoria de inmediato. Si falla la escritura, conservar la baja pendiente y dejar en pausa la recepción cuando se retira un permiso guardado. |
| Quitar de guardados y olvidar podían modificar solo el historial. | Centralizar esas acciones en `QuickSession`. Cortar la sesión entrante que usa el permiso retirado y cancelar cualquier concesión pendiente para ese equipo. |
| Al terminar una sesión, Mac podía volver a registrarse sin consultar el estado de bloqueo. | Consultar `mayRestore`, esperar al desbloqueo y reintentar la escucha tras fallos entrantes del ID fijo. Conservar los límites de reintento y la pausa manual. |
| Un alias inválido suspendía la confianza y un historial ilegible se podía sobrescribir. | Mostrar el error de alias por separado. Conservar intacto el historial ilegible y deshabilitar la aceptación automática en ese estado. |
| Android podía rechazar llamadas después de recuperar el foco antes del desbloqueo. | Revisar bloqueo y visibilidad al volver y al llegar la solicitud. Mantener la comprobación de identidad, la preferencia de espera y el plazo original. |
| Android podía abrir la vista automática de una Mac sin comprobar el foco. | Exigir la app visible, activa y desbloqueada para abrir la vista automáticamente y recordar el destino. |

## Plan aplicado por los agentes

1. Opus y Hydrogen implementaron `QuickSessionPolicy` en Swift y Java y la integraron en las transiciones de llamada por ID. Hydrogen preparó 24 casos comunes en `tests/direct/session-permissions.txt`. Ambos programas de prueba leen el mismo archivo.
2. Una llamada automática exige ser el receptor de una llamada por ID fijo local y conservar la autorización del equipo identificado. Para abrir se requiere negociación e intercambio de oferta y respuesta. Para finalizar se comprueban la apertura real del canal y la verificación de ambos extremos. La aceptación automática se vuelve a validar en cada paso.
3. La sesión con ID temporal local no hereda acceso automático ni guarda al visitante en el historial de ese anfitrión. La aceptación manual sigue disponible. El QR manual conserva su comprobación. Guardar un equipo por sí solo no concede control.
4. Opus corrigió historial, revocación y reanudación en Mac. Hydrogen corrigió las transiciones de bloqueo y foco en Android. El permiso de control de pantalla, el NIP del anfitrión Mac, la aprobación de archivos y los avisos de captura de Android siguen separados.

## Cambios que devolví durante la revisión

- **Mac.** Reproduje que el permiso podía reaparecer al reiniciar antes de la siguiente escritura correcta. Opus agregó un registro de bajas pendientes en las preferencias de Kiwy. Guarda únicamente el UUID local de la fila y las operaciones que restringen acceso. Se aplican antes de mostrar el historial y se eliminan al guardarlo. La prueba cubre operaciones acumuladas, otros equipos y una autorización posterior explícita.
- **Android.** El primer cambio limitaba a cinco segundos la revisión del foco incluso con una solicitud pendiente. Hydrogen separó los reintentos en reposo de la espera autorizada, que mantiene su plazo total de 55 segundos. También eliminó validaciones duplicadas y corrigió un camino que podía intentar cerrar dos veces al perder la autorización.

## Verificación independiente

| Prueba | Resultado |
| --- | --- |
| Política de las dos plataformas | Generé las 128 combinaciones de siete entradas binarias por separado. Las cuatro salidas coincidieron en Swift y Java. Los 24 casos del repositorio son distintos y coinciden con esa referencia. |
| Historial de Mac en directorios desechables | Antes del cambio fallaban seis de siete escenarios. Después pasaron los siete, incluidas las bajas, la protección frente a altas fallidas, el alias y el historial dañado. |
| Reinicio durante un fallo de escritura | Pasaron las cuatro variantes de baja. Probé otra lectura dañada, un segundo intento con carpeta de solo lectura y una reautorización expresa. Tres procesos de prueba separados confirmaron que una revocación pendiente llega al disco en el siguiente arranque. |
| Llamadas sintéticas de Mac | 28 comprobaciones aprobadas en dos extremos WebRTC con señalización simulada en memoria. Incluyen aceptación manual, confianza en un solo sentido, ID temporal, bloqueo simulado, baja durante negociación, tres formas de retirar acceso en vivo y aislamiento de otro equipo. |
| Mac integrada | Compilación Debug y Release, ejecutable sintético y 42 comprobaciones del visor aprobadas. Se omitió la prueba de identidad en Secure Enclave con la Mac bloqueada. |
| Android integrado | Compilación de las fuentes con API 35 y Java 11. Pasaron los 17 programas de prueba, incluidos foco, bloqueo, vencimiento, cambio de identidad y revocación. |
| Coordinación por ID | Pasaron las seis pruebas locales de `tests/quick.test.mjs`, incluidas respuestas atrasadas, rechazo y desconexión tras el intercambio. |

Las pruebas del repositorio se ejecutan con `bash macos/Tests/test-viewer.sh`, `bash android/tests/run.sh` y `node --test tests/quick.test.mjs` con las dependencias locales disponibles. Las simulaciones independientes se ejecutaron en copias de prueba. No hubo llamadas a equipos de usuarios ni despliegues.

## Límites y próximo paso

- **Pérdida simultánea de almacenamiento.** Si fallan tanto el historial como las preferencias, la baja solo queda en memoria. Ante el aviso de escritura, recuperar el almacenamiento y confirmar la baja antes de reactivar la recepción. Una preferencia de baja antigua que sobreviva a un cierre justo después de volver a autorizar podría exigir una nueva autorización.
- **Prueba física pendiente.** Validar Mac y F7 Ultra en ambos sentidos, recuperación de foco con la pantalla bloqueada, suspensión y cambio de red. Con una solicitud autorizada, comprobar desbloqueo a los seis segundos y rechazo al vencer los 55. El permiso de espera al bloquear requiere decisión expresa tras retirar y volver a conceder confianza.
- **Pantalla y archivos simultáneos.** Android todavía puede terminar la sesión al recibir una oferta de pantalla durante una transferencia. El protocolo actual carece de una respuesta específica de pantalla ocupada. El próximo cambio debe negociar esa respuesta con versiones anteriores y probar que el archivo termina sin otorgar acceso adicional.
- **Independencia parcial.** La política de sesiones por ID se separó del motor de video. Quedan transiciones en la interfaz y el transporte. Los 22 archivos de `tailrtc/src` todavía coinciden con la base comparada. Windows quedó intacto y sin compilar.
