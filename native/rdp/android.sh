#!/bin/bash
set -eu
cd "$(dirname "$0")"
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/opt/homebrew/share/android-commandlinetools}}"
ndk="${ANDROID_NDK_HOME:-$sdk/ndk/27.3.13750724}"
if [[ ! -f "$ndk/source.properties" ]]; then
    echo "Instala el NDK r27d con sdkmanager 'ndk;27.3.13750724' o define ANDROID_NDK_HOME." >&2
    exit 1
fi
case "$(uname -s)" in
 Darwin) host=darwin-x86_64 ;;
 Linux) host=linux-x86_64 ;;
 *) exit 2 ;;
esac
export PATH="$ndk/toolchains/llvm/prebuilt/$host/bin:$PATH"
export CC_aarch64_linux_android=aarch64-linux-android28-clang
export AR_aarch64_linux_android=llvm-ar
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER=aarch64-linux-android28-clang
export CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS="--remap-path-prefix=$HOME=/build --remap-path-prefix=$PWD=/src -C link-arg=-Wl,-z,max-page-size=16384"
cargo build -j 3 --locked --release --target aarch64-linux-android
