# Seguridad

Kiwy Remote permite controlar una computadora. Usa solo equipos propios o para los que tengas autorización. Revisa los dispositivos autorizados, las reglas de Tailscale y las sesiones antes de compartir. No habilites Funnel. El modo directo heredado y el acceso privado de Kiwy tienen modelos de acceso distintos.

## Por código

- Los doce dígitos identifican un equipo en un servicio, no conceden acceso. El nombre lo elige el usuario. Verifica la primera llamada por un canal independiente. Si cambia la identidad guardada, compruébala antes de olvidar el registro.
- El servidor de vinculación es de confianza. Procesa la credencial propia de ese servidor, la IP, el nombre, el número y los parámetros WebRTC. Un operador malicioso podría suplantar una identidad o sustituir esos parámetros. Para reducir esa dependencia usa Directo manual y compara la huella por otro canal. Nunca registres el contenido de los mensajes del servicio.
- La aceptación automática es opcional, local y para un único sentido. Exige una conexión previa verificada y una decisión explícita del receptor. Vincula el permiso al servidor, a la identidad de cada extremo y a sus números. El servicio de vinculación autentica esas identidades. Si el servicio o el equipo autorizado se ven comprometidos, alguien podría iniciar el enlace y conocer datos de red. Para cancelar futuras autorizaciones desmarca la opción u olvida el contacto. Para cortar una sesión en curso, desconéctala. Al cambiar el equipo o el servidor verifica de nuevo.
- Solo se envían parámetros WebRTC tras aceptar manualmente o por la autorización anterior. La voz, el escritorio, las pulsaciones y los archivos no pertenecen al canal de vinculación. La conexión directa puede continuar sin él. No hay vencimiento por inactividad del usuario. Si sospechas una conexión indebida, desconecta en la aplicación y vuelve a revisar los permisos del sistema.
- Los nombres, alias y miniaturas pueden revelar datos privados a otras personas con acceso a tu sesión local. Usa la opción de olvidar en cada dispositivo donde se guardaron. Quitar un contacto no revoca las copias de archivos que ya recibió.

## Directo

- Intercambia códigos solo con la persona esperada. Contienen direcciones de red, parámetros temporales de ICE y la huella del certificado de sesión. El texto comprimido y el QR se pueden leer y copiar. Ten en cuenta el historial del portapapeles, capturas y respaldos del chat. Si se exponen, cancela y crea otros.
- Antes de confirmar, compara los **20 caracteres completos** por una llamada reconocida o en persona. Ver el mismo texto en un chat controlado por un tercero no comprueba la identidad. Sin esa verificación, alguien que sustituya los dos mensajes de vinculación podría hacerse pasar por la otra persona. Cada vinculación usa una sesión nueva.
- La otra persona puede conocer tu IP. Si activas STUN, Cloudflare ve tu IP y puerto para ayudar a descubrir la ruta. Desactivarlo evita esa consulta. No garantiza que el otro extremo esté en tu red local. Directo no abre puertos permanentes ni cambia la configuración del router.
- El canal [SCTP sobre DTLS](https://www.rfc-editor.org/rfc/rfc8831.html#section-5) protege el contenido y los metadatos de la transferencia en tránsito. Un observador de red puede inferir horario y volumen. El descifrado es automático en destino. La huella SHA-256 detecta discrepancias de contenido, no determina si hay malware. Confirma el nombre y la procedencia antes de abrir. Evita macros y ejecutables inesperados.
- El archivo guardado queda legible según los permisos y copias de seguridad del destino. Android puede preparar una copia temporal privada y algunos proveedores de almacenamiento crean un destino vacío al elegirlo. Comprueba el resultado de la transferencia antes de usar el archivo y elige una carpeta local protegida si no quieres sincronización. Tras una interrupción, descarta las copias incompletas.
- Para intercambiar documentos no hace falta compartir pantalla ni habilitar Accesibilidad. La pantalla puede revelar información privada, y el control permite operar otras aplicaciones con tus permisos. Evita tener sesiones simultáneas y retira el control antes de elegir archivos. Termina la conexión si pierdes de vista al otro usuario. No se requiere acceso desatendido.

## Asistencia temporal con servidor

Verifica el dominio HTTPS del servidor y el nombre del equipo. Compara los seis dígitos antes de autorizar y usa solo imagen cuando no haga falta controlar. Si la persona o el dominio te resultan desconocidos, cancela. El QR y el código de un solo uso dan entrada a la solicitud de vinculación. El control requiere confirmación adicional local y se restringe a la sesión. No muestres códigos de verificación, contraseñas, bancos ni otros datos sensibles mientras transmites. Detén la sesión antes de escribirlos.

Las aplicaciones muestran avisos locales para retirar el control. En Android desactiva el servicio de gestos desde Accesibilidad cuando termines de usarlo. El servidor de señalización conoce los códigos y las descripciones de red. El [despliegue de prueba](pairing/README.md) requiere protección y cuotas adicionales antes de aceptar tráfico de internet.

## Reportes

Evita publicar credenciales, direcciones de equipos, nombres de red, códigos QR, capturas de escritorios o registros completos. En GitHub usa la pestaña **Security → Report a vulnerability** si está habilitada para reportar de forma privada. Si no está disponible, solicita un canal privado al mantenedor sin dar detalles sensibles. Para problemas comunes basta con la versión, el sistema y pasos que usen datos ficticios.

## Publicación

Mantén las credenciales, los archivos de configuración personales y las llaves de firma fuera del proyecto. Revisa el contenido del índice y el historial con un detector de secretos antes de publicar. Si una credencial se expone, revócala en el servicio afectado y sustitúyela.
