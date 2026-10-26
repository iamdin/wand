#!/bin/bash
# HAL callback contract: idle timestamps, one-call period catch-up, ring lifetime.
# Compiles into a temp binary. Does not build or install build/Wand.driver, and the
# test maps only its own shm name (never /dev.vibest.wand.audio).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
TMP="$(mktemp -d /tmp/wand-driver-contract.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

echo "command: clang production bundle -> $TMP/Wand.driver (not install)"
mkdir -p "$TMP/Wand.driver/Contents/MacOS"
clang -O2 -Wall -Wextra -Werror -bundle -fvisibility=hidden \
    -mmacosx-version-min=13.0 \
    -I Sources/CAudioRing/include \
    -framework CoreAudio -framework CoreFoundation \
    Driver/WandDriver.c -o "$TMP/Wand.driver/Contents/MacOS/Wand"

echo "command: clang -DWAND_DRIVER_TEST contract test -> $TMP/wand-driver-contract"
clang -O2 -Wall -Wextra -Werror -mmacosx-version-min=13.0 \
    -DWAND_DRIVER_TEST \
    -I Sources/CAudioRing/include \
    -framework CoreAudio -framework CoreFoundation \
    Driver/WandDriver.c Sources/CAudioRing/AudioRing.c \
    Tests/DriverContract/WandDriverContractTest.c \
    -o "$TMP/wand-driver-contract"

"$TMP/wand-driver-contract"
