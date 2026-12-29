# Seguridad

Kiwy Remote permite controlar una computadora. Usa solo equipos propios o para los que tengas autorización. Revisa los dispositivos autorizados, las reglas de Tailscale y las sesiones antes de compartir. No habilites Funnel. El modo directo heredado y el acceso privado de Kiwy tienen modelos de acceso distintos.

## Asistencia temporal

Verifica el dominio HTTPS del servidor y el nombre del equipo. Compara los seis dígitos antes de autorizar y usa solo imagen cuando no haga falta controlar. Si la persona o el dominio te resultan desconocidos, cancela. El QR y el código de un solo uso dan entrada a la solicitud de vinculación. El control requiere confirmación adicional local y se restringe a la sesión. No muestres códigos de verificación, contraseñas, bancos ni otros datos sensibles mientras transmites. Detén la sesión antes de escribirlos.

Las aplicaciones muestran avisos locales para retirar el control. En Android desactiva el servicio de gestos desde Accesibilidad cuando termines de usarlo. El servidor de señalización conoce los códigos y las descripciones de red. El [despliegue de prueba](pairing/README.md) requiere protección y cuotas adicionales antes de aceptar tráfico de internet.

## Reportes

Evita publicar credenciales, direcciones de equipos, nombres de red, códigos QR, capturas de escritorios o registros completos. En GitHub usa la pestaña **Security → Report a vulnerability** si está habilitada para reportar de forma privada. Si no está disponible, solicita un canal privado al mantenedor sin dar detalles sensibles. Para problemas comunes basta con la versión, el sistema y pasos que usen datos ficticios.

## Publicación

Mantén las credenciales, los archivos de configuración personales y las llaves de firma fuera del proyecto. Revisa el contenido del índice y el historial con un detector de secretos antes de publicar. Si una credencial se expone, revócala en el servicio afectado y sustitúyela.
