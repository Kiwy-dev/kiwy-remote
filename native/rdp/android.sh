#!/bin/bash
set -eu
cd "$(dirname "$0")"
ndk="${ANDROID_NDK_HOME:-$PWD/../../android/.build/ndk/android-ndk-r27d}"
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
