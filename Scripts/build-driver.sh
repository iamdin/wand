#!/bin/bash
# Builds build/Wand.driver, the CoreAudio HAL plug-in (Driver/WandDriver.c), ad-hoc signed.
# Scripts/build.sh calls this and copies the result into Wand.app/Contents/Resources.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/signing.sh

OUT=build/Wand.driver
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS"

clang -O2 -Wall -Wextra -bundle -fvisibility=hidden \
    -mmacosx-version-min=13.0 \
    -I Sources/CAudioRing/include \
    -framework CoreAudio -framework CoreFoundation \
    Driver/WandDriver.c -o "$OUT/Contents/MacOS/Wand"
cp Driver/Info.plist "$OUT/Contents/Info.plist"
codesign --force --sign "$CODESIGN_IDENTITY" --identifier dev.vibest.wand.driver "$OUT"
echo "built $OUT"
