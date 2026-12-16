#!/bin/bash
set -eu
cd "$(dirname "$0")"
./build.sh
app="/Applications/Kiwy Remote.app"

if [[ -e "$app" ]] && [[ "$(defaults read "$app/Contents/Info" CFBundleIdentifier)" != dev.kiwy.remote ]]; then
    echo "Another app occupies $app." >&2
    exit 1
fi
rsync -a --delete ".build/Kiwy Remote.app/" "$app/"
codesign --verify --deep --strict "$app"

cli_target="$app/Contents/MacOS/Kiwy Remote"
if [[ -d /opt/homebrew/bin && -w /opt/homebrew/bin ]]; then
    ln -sf "$cli_target" /opt/homebrew/bin/kiwy-remote
    printf 'Installed %s (CLI: /opt/homebrew/bin/kiwy-remote)\n' "$app"
else
    mkdir -p "$HOME/.local/bin"
    ln -sf "$cli_target" "$HOME/.local/bin/kiwy-remote"
    printf 'Installed %s (CLI: %s/.local/bin/kiwy-remote)\n' "$app" "$HOME"
fi
