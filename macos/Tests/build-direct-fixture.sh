#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
rtc="${TAILREMOTE_WEBRTC_LOCAL_PATH:-$PWD/.build/artifacts/webrtc/WebRTC/WebRTC.xcframework}"
framework="${KIWY_FRAMEWORKS:-$rtc/macos-x86_64_arm64}"
swiftc -module-cache-path "${SWIFT_MODULECACHE_PATH:-$HOME/.cache/clang/ModuleCache}" -swift-version 5 -target "$(uname -m)-apple-macos13.0" -parse-as-library \
  -F "$framework" -Xlinker -rpath -Xlinker "$framework" \
  Viewer/{RemoteInput,RTCControls,KiwyPairInput,DirectVideoPolicy,KiwyPairMedia,DirectCode,DirectLink,DirectSession,DirectFiles,DirectStreams,DirectHistory,QuickIdentity,QuickSessionPolicy,QuickSession,DirectQR,TransferPIN}.swift \
  Tests/{SyntheticMedia,QuickLocalFixture,DirectFixture}.swift -o "${1:?Specify temporary executable path}"
