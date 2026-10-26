#!/bin/bash
# Builds build/Wand.driver, the CoreAudio HAL plug-in (Driver/WandDriver.c), ad-hoc signed.
# Scripts/build.sh calls this and copies the result into Wand.app/Contents/Resources.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/signing.sh

OUT=build/Wand.driver
BIN="$OUT/Contents/MacOS/Wand"
SOURCES=(Driver/WandDriver.c Driver/Info.plist Sources/CAudioRing/include/AudioRing.h Scripts/build-driver.sh)

# Incremental: re-signing changes the bytes, the helper then reinstalls the driver and restarts
# coreaudiod, which drops the "Wand" device from apps that are using it. Only rebuild on change.
if [[ -f "$BIN" ]]; then
    stale=0
    for f in "${SOURCES[@]}"; do [[ "$f" -nt "$BIN" ]] && stale=1; done
    if [[ $stale == 0 ]]; then echo "driver up to date ($OUT)"; exit 0; fi
fi

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS"

clang -O2 -Wall -Wextra -bundle -fvisibility=hidden \
    -arch arm64 \
    -mmacosx-version-min=13.0 \
    -I Sources/CAudioRing/include \
    -framework CoreAudio -framework CoreFoundation \
    Driver/WandDriver.c -o "$OUT/Contents/MacOS/Wand"
cp Driver/Info.plist "$OUT/Contents/Info.plist"
codesign --force --sign "$CODESIGN_IDENTITY" --identifier dev.vibest.wand.driver "$OUT"
echo "built $OUT"
