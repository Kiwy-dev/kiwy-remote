#!/bin/bash
set -eu
cd "$(dirname "$0")"
./build.sh
app="/Applications/Kiwy Remote.app"

./verify-update.sh "$app" ".build/Kiwy Remote.app"
stage=$(mktemp -d /Applications/.kiwy-install.XXXXXX)
trap 'rm -rf "$stage"' EXIT
ditto ".build/Kiwy Remote.app" "$stage/Kiwy Remote.app"
./verify-update.sh "$app" "$stage/Kiwy Remote.app"
was_running=0
if pgrep -u "$(id -u)" -x 'Kiwy Remote' >/dev/null; then
    curl -fsS --max-time 5 http://127.0.0.1:17581/api/status | python3 -c '
import json,sys
if json.load(sys.stdin).get("connections") != 0: sys.exit("Hay sesiones activas. Actualización cancelada.")
'
    was_running=1
    osascript -e 'tell application id "dev.kiwy.remote" to quit'
    for _ in {1..40}; do
        pgrep -u "$(id -u)" -x 'Kiwy Remote' >/dev/null || break
        sleep 0.25
    done
    if pgrep -u "$(id -u)" -x 'Kiwy Remote' >/dev/null; then
        echo "Kiwy Remote sigue en uso." >&2
        exit 1
    fi
fi
# Replace the entire bundle in one operation, including any changed framework binaries.
swap_bundle() {
    python3 - "$app" "$stage/Kiwy Remote.app" <<'PYTHON'
import ctypes, os, sys
target, staged = map(os.fsencode, sys.argv[1:])
if os.path.exists(target):
    libc=ctypes.CDLL(None,use_errno=True)
    if libc.renamex_np(target,staged,2):  # RENAME_SWAP on Darwin
        err=ctypes.get_errno()
        raise OSError(err,os.strerror(err))
else:
    os.rename(staged,target)
PYTHON
}
swap_bundle
if ! codesign --verify --deep --strict "$app"; then
    if [[ -d "$stage/Kiwy Remote.app" ]]; then swap_bundle; fi
    exit 1
fi
if [[ "$was_running" == 1 ]]; then
    if [[ "${KIWY_RESTORE_SETTINGS:-0}" == 1 ]]; then
        open -g "$app" --args --restore-settings
    else
        open "$app"
    fi
fi

cli_target="$app/Contents/MacOS/Kiwy Remote"
if [[ -d /opt/homebrew/bin && -w /opt/homebrew/bin ]]; then
    ln -sf "$cli_target" /opt/homebrew/bin/kiwy-remote
    printf 'Installed %s (CLI: /opt/homebrew/bin/kiwy-remote)\n' "$app"
else
    mkdir -p "$HOME/.local/bin"
    ln -sf "$cli_target" "$HOME/.local/bin/kiwy-remote"
    printf 'Installed %s (CLI: %s/.local/bin/kiwy-remote)\n' "$app" "$HOME"
fi
