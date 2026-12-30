#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
rtc="${TAILREMOTE_WEBRTC_LOCAL_PATH:-$PWD/.build/artifacts/webrtc/WebRTC/WebRTC.xcframework}"
framework="${KIWY_FRAMEWORKS:-$rtc/macos-x86_64_arm64}"
flags=(-parse-as-library -swift-version 5 -target "$(uname -m)-apple-macos13.0")
swiftc "${flags[@]}" Sources/KiwyReleaseFeed/MacRelease.swift Tests/MacReleaseChecks.swift -o "$build/releases"
"$build/releases"
if [[ "${1:-}" == "--releases-only" ]]; then exit 0; fi
swiftc "${flags[@]}" Viewer/SessionPolicy.swift Viewer/RemoteInput.swift Tests/SessionPolicyChecks.swift -o "$build/session"
"$build/session"
swiftc "${flags[@]}" Viewer/QuickSessionPolicy.swift Tests/QuickSessionPolicyChecks.swift -o "$build/quick-policy"
"$build/quick-policy" ../tests/direct/session-permissions.txt
swiftc "${flags[@]}" Viewer/DirectVideoPolicy.swift Tests/DirectVideoPolicyChecks.swift -o "$build/video-policy"
"$build/video-policy"
[[ -d "$framework/WebRTC.framework" ]] || { printf '%s\n' "Instala la dependencia de WebRTC con swift package resolve o define KIWY_FRAMEWORKS." >&2; exit 1; }
swiftc "${flags[@]}" -F "$framework" -Xlinker -rpath -Xlinker "$framework" Viewer/{RemoteInput,RTCControls,KiwyPairInput,DirectVideoPolicy,KiwyPairMedia}.swift Tests/{SyntheticMedia,PairMediaChecks}.swift -o "$build/peers"
"$build/peers"
swiftc "${flags[@]}" Viewer/ReceiveFolders.swift Tests/ReceiveFoldersChecks.swift -o "$build/folders"
"$build/folders"
swiftc "${flags[@]}" -F "$framework" -Xlinker -rpath -Xlinker "$framework" \
  Viewer/{RemoteInput,RTCControls,KiwyPairInput,DirectVideoPolicy,KiwyPairMedia,DirectCode,DirectLink,DirectSession,DirectFiles,DirectStreams,DirectHistory,QuickIdentity,QuickSessionPolicy,QuickSession,DirectQR,TransferPIN}.swift \
  Tests/{SyntheticMedia,DirectChecks}.swift -o "$build/direct"
"$build/direct"
swiftc "${flags[@]}" Viewer/TransferPIN.swift Tests/TransferPINChecks.swift -o "$build/pin"
"$build/pin"
swiftc "${flags[@]}" -F "$framework" -Xlinker -rpath -Xlinker "$framework" \
  Viewer/{RemoteInput,RTCControls,KiwyPairInput,DirectVideoPolicy,KiwyPairMedia,DirectCode,DirectLink,DirectSession,DirectFiles,DirectStreams,DirectHistory,QuickIdentity,QuickSessionPolicy,QuickSession,DirectQR,TransferPIN,ReceiveSelection,ReceiveFolders,KiwyDesign}.swift \
  Tests/{SyntheticMedia,ReceiveSelectionChecks}.swift -o "$build/selection"
"$build/selection"
