# Asistencia sin VPN con servidor · Vista previa

Para intercambiar una invitación y una respuesta directamente, consulta [Directo](DIRECT.md). Esta página describe únicamente el modo opcional con servidor.

La app necesita un servidor HTTPS de confianza que ambos equipos puedan alcanzar. El código de 12 dígitos y el QR son alternativas para la misma invitación. Ambos se invalidan en el primer uso y vencen a los tres minutos. No hay claves TOTP compartidas. En las dos pantallas se comparan seis dígitos por un canal distinto y se aprueba la sesión. El equipo que comparte elige después el monitor y si permite controlar. Cerrar o salir invalida los permisos del servidor para ambos participantes. Las sesiones aprobadas se renuevan con cada consulta de estado de ambos clientes, sin límite de duración. Tras 30 minutos sin noticias de cualquiera de los dos, el servidor elimina la sala abandonada. Para volver a llamar desde guardados consulta [Por código](QUICK.md).

## Servidor para desarrollo

Desde la raíz y con Node 22 o posterior ejecuta `node --test tests/pairing.test.mjs` y `node pairing/server.mjs`. De forma predeterminada solo escucha HTTP en 127.0.0.1, puerto 8787, para pruebas o detrás de un proxy TLS local. Las apps requieren HTTPS con certificado válido. Windows necesita además un nombre DNS. No uses direcciones de servidores que no controles o no reconozcas.

| Variable | Efecto |
|---|---|
| KIWY_BIND, KIWY_PORT | Interfaz y puerto de escucha. Fuera de loopback se exige TLS en el proceso. |
| KIWY_TLS_CERT, KIWY_TLS_KEY | Rutas a la cadena PEM y a la clave privada del servidor. Mantenerlas fuera del repo y de las apps. |
| KIWY_STUN | URI STUN propia, como `stun:relay.example.org:3478`. Se omite por defecto. |
| KIWY_TURN, KIWY_TURN_SECRET | URI TURN propia y secreto compartido con coturn para generar credenciales efímeras. Nunca se envía el secreto a los clientes. |

El proceso único mantiene en RAM nombres, códigos, datos temporales de sesión y descripciones WebRTC. No guarda grabaciones. El servidor de señalización es de confianza y conoce los valores de comparación y los datos de conexión. Los seis dígitos permiten detectar una invitación equivocada, pero no autentican un servidor malicioso. WebRTC transporta pantalla y control mediante sus protocolos cifrados. STUN ayuda a encontrar una ruta directa. TURN reenvía paquetes cuando esa ruta falla. No hay TURN precontratado. Sin STUN o TURN algunos pares no podrán conectar.

El piloto es para pruebas privadas. Antes de abrir acceso por internet restringe quién puede crear salas y usar TURN, con cuotas por usuario y por IP, límites de tráfico y alertas. En un proxy aplica esos límites en el borde, conserva la verificación TLS, desactiva el registro de cuerpos y cabeceras de autorización y evita exponer el puerto de desarrollo. Las sesiones actuales no sobreviven al reinicio del servidor. La API no tiene cuentas, registro de equipos permanente ni control de facturación.

## Alcance

- Mac usa SwiftUI, AppKit y ScreenCaptureKit. Para retirar control pulsa el botón de la barra de menús o Control + Mayús + F8 si el sistema permite registrar el atajo. El visor libera el teclado con F8 o la tecla configurada. La asistencia usa la sesión desbloqueada sin servicio privilegiado.
- Windows usa WPF y WebView2 con contenido local para WebRTC. El control del anfitrión exige un solo monitor y compartirlo completo. Ctrl + Alt + F8 termina la asistencia.
- Android usa MediaProjection y una notificación durante la transmisión. El servicio opcional de Accesibilidad permite toques y deslizamientos, sin teclado remoto ni lectura del árbol de ventanas. La disponibilidad depende del fabricante. Usa Detener en la notificación y desactiva el servicio cuando no lo necesites.
- En este modo no se transportan audio, archivos, portapapeles ni contraseñas del sistema. No se admiten acceso desatendido ni desbloqueo remoto. Las funciones correspondientes del modo privado con Tailscale siguen separadas.

## Verificación

Las pruebas del servicio recorren las nueve combinaciones lógicas. Prueba también cada dirección con equipos reales, con y sin TURN, con permisos concedidos y denegados. Antes de permitir control, al revocar y al perder la red, verifica que no se aplique ninguna entrada nueva y que se liberen teclas y botones. Verifica orientación, ventanas protegidas, bloqueo, cierre, caducidad y residuos en el equipo receptor. Un cambio de identidad de firma requiere volver a validar permisos y actualizaciones.
