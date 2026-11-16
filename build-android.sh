#!/bin/sh
# Standalone Sonora build; no third-party application APK is needed.
set -eu
PROJECT_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
export JAVA_HOME="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"
export ANDROID_HOME="${ANDROID_HOME:-/Users/user/Library/Android/sdk}"
FLUTTER_BIN="${FLUTTER_BIN:-/Users/user/flutter/bin/flutter}"
cd "$PROJECT_ROOT"
"$FLUTTER_BIN" build apk --release --target-platform android-arm64 --no-pub
"$ANDROID_HOME/build-tools/36.0.0/zipalign" -P 16 -c 4 build/app/outputs/flutter-apk/app-release.apk
"$ANDROID_HOME/build-tools/36.0.0/apksigner" verify build/app/outputs/flutter-apk/app-release.apk
