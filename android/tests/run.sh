#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export PATH="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17}/bin:$PATH"
mkdir -p .build/tests
javac -d .build/tests tests/*.java src/dev/kiwy/remote/{Address,IncomingFile,Pinch,Trackpad,Shortcut,Quality,PointerMotion}.java
java -ea -cp .build/tests dev.kiwy.remote.TrackpadTest
java -ea -cp .build/tests dev.kiwy.remote.GestureAndAddressTest
java -ea -cp .build/tests dev.kiwy.remote.ShortcutTest
java -ea -cp .build/tests dev.kiwy.remote.QualityTest
java -ea -cp .build/tests dev.kiwy.remote.PointerMotionTest

java -ea -cp .build/tests dev.kiwy.remote.TransferTest
