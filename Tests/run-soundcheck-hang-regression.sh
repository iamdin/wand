#!/bin/sh
# Sound-check hang regression. Injected blocking backend; does not open a device,
# prompt for the microphone, or launch Wand.
#   Tests/run-soundcheck-hang-regression.sh
set -eu
cd "$(dirname "$0")/.."

python3 - << 'PY'
import pathlib
card = pathlib.Path("Sources/WandApp/Window/SoundCheckCard.swift").read_text()
mic = pathlib.Path("Sources/WandApp/Audio/MicTester.swift").read_text()
strings = pathlib.Path("Packaging/Localization/zh-Hans.lproj/Localizable.strings").read_text()
if "tester.recordRequested" not in card:
    raise SystemExit("FAIL: Record toggle does not follow the request")
if 'get: { tester.armed }' in card:
    raise SystemExit("FAIL: Record toggle treats confirmed ready as the request")
if "MicTester.unavailableMessage" not in card or "MicTester.startingMessage" not in card:
    raise SystemExit("FAIL: sound check card dropped the hang copy")
for key in ("Starting the microphone…", "The microphone didn't respond. Try again."):
    if f'"{key}" = ' not in strings:
        raise SystemExit(f"FAIL: missing zh-Hans key: {key}")
# HAL entry points stay inside the live backend, not the main-actor methods.
live = mic.split("static let live", 1)[1]
head = mic.split("static let live", 1)[0]
for needle in ("AudioObjectGetPropertyData", "AudioUnitSetProperty", "AVAudioEngine("):
    if needle in head:
        raise SystemExit(f"FAIL: {needle} is still outside the live backend")
    if needle not in live:
        raise SystemExit(f"FAIL: live backend lost {needle}")
print("sound check sources keep HAL behind the live backend")
PY

swiftc -parse-as-library -o /tmp/wand-soundcheck-hang \
  Tests/SoundCheckHangRegression.swift \
  Sources/WandApp/Audio/MicTester.swift \
  Sources/WandApp/Window/Onboarding.swift \
  Sources/WandApp/AppLog.swift
/tmp/wand-soundcheck-hang
