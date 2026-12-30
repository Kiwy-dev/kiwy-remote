#!/bin/bash
# Local H.264 comparison. Synthetic pixels and data only. Never installs a product.
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$root"
rtc=${TAILREMOTE_WEBRTC_LOCAL_PATH:-"$root/macos/.build/artifacts/webrtc/WebRTC/WebRTC.xcframework"}
native=${KI_LIB:-"$root/native/rdp/target/release/libkiwy_desktop.a"}
if [[ ! -d "$rtc/macos-x86_64_arm64" || ! -f "$native" ]];then
    echo 'Prepare the macOS dependencies (WebRTC.xcframework and libkiwy_desktop.a) first.' >&2
    exit 1
fi
rtc="$(cd "$rtc" && pwd -P)"
native="$(cd "$(dirname "$native")" && pwd -P)/$(basename "$native")"
export TAILRTC_MBEDTLS_PREFIX=${TAILRTC_MBEDTLS_PREFIX:-"$root/tailrtc/.deps/mbedtls-min"}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Inject a non-UI entry point and the two test-only dependencies in a scratch package.
tar -cf - macos/{Package.swift,Sources,Viewer,Tests} shared tailrtc/{include,src} | tar -xf - -C "$work"
cd "$work/macos"
# Keep the binary target relative even when /var points to /private/var.
ln -s "$rtc" WebRTC.xcframework
export TAILREMOTE_WEBRTC_LOCAL_PATH=WebRTC.xcframework
sed -i '' 's/\.executableTarget(name: "TailRemote", dependencies: \["CTailRTC"/.executableTarget(name: "TailRemote", dependencies: [webrtcDep, "RTCAudioDeviceSupport", "CTailRTC"/' Package.swift
grep -q 'name: "TailRemote", dependencies: \[webrtcDep' Package.swift
sed -i '' '/^@main$/d' Sources/TailRemote/App.swift
cp Tests/VideoLab/VideoLab.swift Tests/MediaTransportTests/{BlackBoxReceiverMedia,BlackBoxReceiverPeer,SyntheticMediaGenerator,UDPImpairmentProxy}.swift Sources/TailRemote/
swift build --disable-keychain -c release --product TailRemote -j 4 -Xswiftc -DKIWY_RTC_LAB \
    -Xlinker "$native" -Xlinker -lz >&2
lib="$PWD/.build/release"
export DYLD_FRAMEWORK_PATH="$lib:$rtc/macos-x86_64_arm64"
unset KIWY_LAB_ENCODER KIWY_LAB_PLAYOUT_MS
for scenario in "${@:-local}"; do
    "$lib/TailRemote" tailrtc "$scenario"
    "$lib/TailRemote" kiwyrtc "$scenario"
    KIWY_LAB_PLAYOUT_MS=40 "$lib/TailRemote" kiwyrtc "$scenario"
    KIWY_LAB_PLAYOUT_MS=40 KIWY_LAB_ENCODER=vt "$lib/TailRemote" kiwyrtc "$scenario"
done
