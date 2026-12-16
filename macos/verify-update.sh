#!/bin/bash
# Check both directions. Permissions are tied to the signed identity, not just the bundle ID.
set -euo pipefail
current=$1
candidate=$2
requirement() {
    /usr/bin/codesign -d -r- "$1" 2>&1 | sed -n 's/^# //;s/^designated => //p'
}
check_bundle() {
    [[ -d "$1" && ! -L "$1" ]] || { echo "Paquete no válido." >&2; exit 1; }
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist")" == dev.kiwy.remote ]] ||
        { echo "El paquete no corresponde a Kiwy Remote." >&2; exit 1; }
    /usr/bin/codesign --verify --strict --deep "$1"
}
check_bundle "$candidate"
new=$(requirement "$candidate")
if [[ -z "$new" || "$new" == *cdhash* ]] || /usr/bin/codesign -dv "$candidate" 2>&1 | grep -F 'Signature=adhoc' >/dev/null; then
    echo "La compilación no tiene una firma estable. Se conserva la instalación anterior." >&2
    exit 1
fi
if [[ -e "$current" || -L "$current" ]]; then
    check_bundle "$current"
    old=$(requirement "$current")
    if [[ "$old" == cdhash* ]] && /usr/bin/codesign -dv "$current" 2>&1 | grep -F 'Signature=adhoc' >/dev/null; then
        echo "Migración de firma temporal a estable. macOS puede solicitar permisos al cambiar de identidad." >&2
    elif [[ -z "$old" ]] || ! /usr/bin/codesign --verify -R "=$old" "$candidate" 2>/dev/null ||
         ! /usr/bin/codesign --verify -R "=$new" "$current" 2>/dev/null; then
        echo "La identidad de firma cambió. Se conserva la versión instalada." >&2
        exit 1
    fi
fi
