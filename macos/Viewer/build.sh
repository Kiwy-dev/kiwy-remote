#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
rtc=.build/artifacts/webrtc/WebRTC/WebRTC.xcframework
if [[ ! -d "$rtc" ]]; then swift package --disable-keychain resolve; fi
lib="$rtc/macos-x86_64_arm64"
dest="dist/Kiwy Remote Visor.app/Contents"
mkdir -p "$dest"/{MacOS,Frameworks,Resources}
swiftc -O -parse-as-library -target arm64-apple-macos13.0 -F "$lib" -framework WebRTC -Xlinker -rpath -Xlinker @executable_path/../Frameworks Viewer/*.swift -o "$dest/MacOS/KiwyViewer"
ditto "$lib/WebRTC.framework" "$dest/Frameworks/WebRTC.framework"
cp "$rtc/LICENSE" "$dest/Resources/WebRTC-LICENSE"
cp Packaging/Kiwy\ Remote.icns ../LICENSE ../THIRD_PARTY_LICENSES.md "$dest/Resources/"
cp Packaging/Info.plist "$dest/Info.plist"
for row in 'CFBundleIdentifier dev.kiwy.remote.viewer' 'CFBundleName Kiwy Remote Visor' 'CFBundleDisplayName Kiwy Remote Visor' 'CFBundleExecutable KiwyViewer' 'LSUIElement false' 'CFBundleVersion 0.8.0' 'CFBundleShortVersionString 0.8.0';do
 /usr/libexec/PlistBuddy -c "Set :${row%% *} ${row#* }" "$dest/Info.plist"
done
codesign --force --sign - "$dest/Frameworks/WebRTC.framework"
codesign --force --sign - "$dest/.."
codesign --verify --deep --strict "$dest/.."
