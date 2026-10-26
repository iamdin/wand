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
app = pathlib.Path("Sources/WandApp/AppDelegate.swift").read_text()
predicate = app.split("var soundCheckActive", 1)[1].split("func applicationShouldHandleReopen", 1)[0]
if "micTester.armed" in predicate:
    raise SystemExit("FAIL: sound check still requires a running engine")
if "SoundCheckRoute.active" not in predicate:
    raise SystemExit("FAIL: AppDelegate sound check does not use SoundCheckRoute")
if "if !holding || self.soundCheckActive" not in app or "!(self?.soundCheckActive ?? false)" not in app:
    raise SystemExit("FAIL: Siri routing no longer follows soundCheckActive")
print("sound check sources keep HAL behind the live backend")
PY

swiftc -parse-as-library -o /tmp/wand-soundcheck-hang \
  Tests/SoundCheckHangRegression.swift \
  Sources/WandApp/Audio/MicTester.swift \
  Sources/WandApp/Window/Onboarding.swift \
  Sources/WandApp/AppLog.swift
/tmp/wand-soundcheck-hang
