# Contribuir a Kiwy Remote

Abre una rama para cada cambio. Identifica la plataforma afectada, cómo reproducir el problema y qué comprobaste. Usa nombres ficticios como `desktop.example.ts.net` en pruebas y capturas.

- El acceso y los permisos de la Mac viven en `macos/Sources/TailRemote/KiwyAccounts.swift` y `Server.swift`.
- El visor Android vive en `android/src/dev/kiwy/remote`. Prueba los gestos con `./android/tests/run.sh`.
- La ventana de Windows vive en `windows/KiwyRemote`. Comprueba las direcciones con `dotnet run --project windows/Checks`. El anfitrión usa `windows/host/KiwyMain.cpp` y `HostAuth.cpp`.
- El visor web compartido vive en `web`. Ejecuta `node --test tests/*.test.mjs` y `python3 tests/web_smoke.py` desde la raíz.

Antes de abrir el pull request revisa `git diff --cached`, ejecuta `gitleaks git --redact` sobre la rama y elimina archivos generados. Incluye las pruebas y las limitaciones que quedan. Conserva la licencia AGPL y los avisos de terceros.
