#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export PATH="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17}/bin:$PATH"
mkdir -p .build/tests
javac -d .build/tests tests/*.java src/dev/kiwy/remote/{Address,ReleaseChannel,DirectCode,DirectFile,DirectBatch,QuickProfile,QuickTrust,QuickPause,QuickLockWait,QuickSessionPolicy,TouchCommand,IncomingFile,TransferBatch,PairingPolicy,DirectParallelPolicy,MediaHealth,RemoteKey,Pinch,Trackpad,Shortcut,Quality,VideoProfile,DirectVideoPolicy,PointerMotion}.java
java -ea -cp .build/tests dev.kiwy.remote.TrackpadTest
java -ea -cp .build/tests dev.kiwy.remote.GestureAndAddressTest
java -ea -cp .build/tests dev.kiwy.remote.ShortcutTest
java -ea -cp .build/tests dev.kiwy.remote.QualityTest
java -ea -cp .build/tests dev.kiwy.remote.VideoProfileTest
java -ea -cp .build/tests dev.kiwy.remote.DirectVideoPolicyTest
java -ea -cp .build/tests dev.kiwy.remote.PointerMotionTest

java -ea -cp .build/tests dev.kiwy.remote.TransferTest
java -ea -cp .build/tests dev.kiwy.remote.PairingPolicyTest
java -ea -cp .build/tests dev.kiwy.remote.TouchCommandTest
java -ea -cp .build/tests dev.kiwy.remote.DirectTest
java -ea -cp .build/tests dev.kiwy.remote.DirectParallelPolicyTest
java -Xmx24m -ea -cp .build/tests dev.kiwy.remote.QuickTest
java -ea -cp .build/tests dev.kiwy.remote.QuickTrustTest
java -ea -cp .build/tests dev.kiwy.remote.QuickPauseTest
java -ea -cp .build/tests dev.kiwy.remote.QuickLockWaitTest
java -ea -cp .build/tests dev.kiwy.remote.QuickSessionPolicyTest
java -ea -cp .build/tests dev.kiwy.remote.ReleaseChannelTest
