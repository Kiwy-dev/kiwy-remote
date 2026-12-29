#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17}"
sdk="${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}"
export PATH="$JAVA_HOME/bin:$sdk/build-tools/35.0.0:$PATH"
platform="$sdk/platforms/android-35/android.jar"
mkdir -p .build/{lib/arm64-v8a,resources/drawable,assets} dist
cp ../shared/kiwy-mark.png .build/resources/drawable/kiwy_mark.png
cp ../web/icon-180.png .build/resources/drawable/kiwy.png
cp ../LICENSE ../THIRD_PARTY_LICENSES.md .build/assets/
bash ../native/rdp/android.sh
python3 ../native/rdp/notices.py aarch64-linux-android > .build/assets/Native-Licenses.txt
cp ../native/rdp/target/aarch64-linux-android/release/libkiwy_desktop.so .build/lib/arm64-v8a/
cd .build
manifest=../AndroidManifest.xml
apk=../dist/Kiwy-Remote-Android-arm64.apk
# Never package the main release under the separate trial application ID.
grep -Fq 'package="dev.kiwy.remote"' "$manifest"
v=150.7871.10
if ! test -s rtc.aar; then
 curl --retry 2 -fsSL "https://repo.maven.apache.org/maven2/io/github/webrtc-sdk/android/$v/android-$v.aar" -o rtc.aar
fi
echo 'a7fce0bd117e52e7dcf5f89a8a706ff4b7c03fb54f496fb404a03f87b215e343  rtc.aar' | shasum -a 256 -c -
if ! test -s zxing.jar; then
 curl --retry 2 -fsSL https://repo.maven.apache.org/maven2/com/google/zxing/core/3.5.3/core-3.5.3.jar -o zxing.jar
fi
echo '8d8064c1636fdaef7189dd9055c7d59950a8940a12f2293956446ec3c109fd82  zxing.jar' | shasum -a 256 -c -
cp ../ZXing-LICENSE.txt ../Java-WebSocket-LICENSE.txt ../SLF4J-LICENSE.txt assets/
fetch_jar(){
 local name=$1 path=$2 digest=$3
 if ! test -s "$name"; then curl --retry 2 -fsSL "https://repo.maven.apache.org/maven2/$path" -o "$name"; fi
 echo "$digest  $name" | shasum -a 256 -c -
}
fetch_jar Java-WebSocket-1.6.1.jar org/java-websocket/Java-WebSocket/1.6.1/Java-WebSocket-1.6.1.jar 4ad9ff6bb4d6910488a71b08d2a02545852ac327c37a38844f525f9e0332b6d5
fetch_jar slf4j-api-2.0.20.jar org/slf4j/slf4j-api/2.0.20/slf4j-api-2.0.20.jar 7e1446499b359675d8aabe6af2de86b85e72ae8a2a932c0b40d0e5ba57097439
fetch_jar slf4j-nop-2.0.20.jar org/slf4j/slf4j-nop/2.0.20/slf4j-nop-2.0.20.jar 6522080396fb339e99bae40d329a06d18d3190dc864020ac4ca943519d0fd85b
extra=(Java-WebSocket-1.6.1.jar slf4j-api-2.0.20.jar slf4j-nop-2.0.20.jar)
mkdir -p META-INF/services
unzip -p slf4j-nop-2.0.20.jar META-INF/services/org.slf4j.spi.SLF4JServiceProvider > META-INF/services/org.slf4j.spi.SLF4JServiceProvider
unzip -oq rtc.aar classes.jar
unzip -p rtc.aar jni/arm64-v8a/libjingle_peerconnection_so.so >lib/arm64-v8a/libjingle_peerconnection_so.so
rm -rf classes dex
mkdir classes dex
javac -encoding UTF-8 --release 11 -classpath "$platform:classes.jar:zxing.jar:Java-WebSocket-1.6.1.jar:slf4j-api-2.0.20.jar" -d classes ../src/dev/kiwy/remote/*.java
jar cf app.jar -C classes .
d8 --min-api 28 --lib "$platform" --output dex app.jar classes.jar zxing.jar "${extra[@]}"
aapt2 compile --dir ../res -o res.zip
aapt2 compile --dir resources -o icon.zip
aapt2 link -o unsigned.apk -I "$platform" --manifest "$manifest" -A assets res.zip icon.zip
zip -q unsigned.apk META-INF/services/org.slf4j.spi.SLF4JServiceProvider
zip -q -0 unsigned.apk lib/arm64-v8a/*.so
(cd dex && zip -q ../unsigned.apk classes*.dex)
zipalign -P 16 -f 4 unsigned.apk aligned.apk
keystore="${KIWY_ANDROID_DEBUG_KEYSTORE:-$PWD/debug.keystore}"
if [[ ! -f "$keystore" && -n "${KIWY_ANDROID_DEBUG_KEYSTORE:-}" ]]; then
 echo "Falta el almacén de desarrollo indicado." >&2
 exit 1
fi
if [[ ! -f "$keystore" ]]; then
 (umask 077; keytool -genkeypair -keystore "$keystore" -storepass android -keypass android -alias androiddebugkey -dname "CN=Android Debug,O=Android,C=US" -keyalg RSA -keysize 2048 -validity 3650)
fi
apksigner sign --ks "$keystore" --ks-pass pass:android --out "$apk" aligned.apk
apksigner verify --verbose "$apk"
shasum -a 256 "$apk"
