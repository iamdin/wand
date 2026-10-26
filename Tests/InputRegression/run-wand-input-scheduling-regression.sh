#!/bin/bash
# Behavioral regression for Wand input scheduling and the Siri safety latch.
# Does not change keyboard preferences, accessibility, or input monitoring.
# Hardware gap: does not open a Siri Remote or a real tracking menu.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
TMP="$(mktemp -d /tmp/wand-input-regression.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

echo "command: clang -dynamiclib -framework CoreGraphics -o $TMP/libWandInputCapture.dylib Tests/InputRegression/WandInputCapture.c"
clang -dynamiclib -framework CoreGraphics -o "$TMP/libWandInputCapture.dylib" Tests/InputRegression/WandInputCapture.c

SOURCES=(
  Sources/WandApp/AppLog.swift
  Sources/WandApp/Localization.swift
  Sources/WandApp/Dictation/Hotkey.swift
  Sources/WandApp/Mapping/KeyAction.swift
  Sources/WandApp/Mapping/Shortcut.swift
  Sources/WandApp/Mapping/KeyMappings.swift
  Sources/WandApp/Remote/RemoteButton.swift
  Sources/WandApp/Remote/RemoteKey.swift
  Sources/WandApp/Remote/RemoteButtons.swift
  Sources/WandApp/Mapping/KeyRemapper.swift
)
SWIFTC=(swiftc -swift-version 5 -framework AppKit -framework CoreGraphics -framework IOKit -framework Combine)

echo "command: ${SWIFTC[*]} ${SOURCES[*]} Sources/WandApp/Dictation/DictationHold.swift Tests/InputRegression/WandInputSchedulingRegression.swift -o $TMP/wand-input-regression-fixed"
"${SWIFTC[@]}" "${SOURCES[@]}" Sources/WandApp/Dictation/DictationHold.swift \
  Tests/InputRegression/WandInputSchedulingRegression.swift -o "$TMP/wand-input-regression-fixed"

# Temporary copy: original held-only guard, and safety release clears the hold
# via release(). The interval stays injectable so the proof does not wait 120s.
# The timer stays on the default run-loop mode, as it was before the fix.
cat > "$TMP/DictationHold.swift" << 'EOF'
import Foundation

final class DictationHold {
    static let maxHoldSeconds: TimeInterval = 120
    var safetyInterval: TimeInterval = DictationHold.maxHoldSeconds
    private var held: SiriHold?
    private var timer: Timer?
    var onChange: ((Bool) -> Void)?
    var shouldSendHotkey: () -> Bool = { true }
    private var sent = false

    var isHolding: Bool { held != nil }

    func siri(pressed: Bool) {
        if pressed {
            guard held == nil else { return }
            let key = SiriHold.selected
            sent = shouldSendHotkey()
            if sent { key.post(down: true) }
            held = key
            timer = Timer.scheduledTimer(withTimeInterval: safetyInterval, repeats: false) { [weak self] _ in
                AppLog.write("hotkey released by safety timer")
                self?.release()
            }
            onChange?(true)
        } else {
            release()
        }
    }

    func release() {
        timer?.invalidate()
        timer = nil
        guard let key = held else { return }
        if sent { key.post(down: false) }
        sent = false
        held = nil
        onChange?(false)
    }
}
EOF

echo "command: ${SWIFTC[*]} ${SOURCES[*]} $TMP/DictationHold.swift Tests/InputRegression/WandInputSchedulingRegression.swift -o $TMP/wand-input-regression-restored"
"${SWIFTC[@]}" "${SOURCES[@]}" "$TMP/DictationHold.swift" \
  Tests/InputRegression/WandInputSchedulingRegression.swift -o "$TMP/wand-input-regression-restored"

export DYLD_INSERT_LIBRARIES="$TMP/libWandInputCapture.dylib"

echo "command: DYLD_INSERT_LIBRARIES=$DYLD_INSERT_LIBRARIES WAND_INPUT_CAPTURE=$TMP/fixed.txt $TMP/wand-input-regression-fixed"
WAND_INPUT_CAPTURE="$TMP/fixed.txt" "$TMP/wand-input-regression-fixed"

echo "command: WAND_INPUT_CAPTURE=$TMP/fixed-latch.txt $TMP/wand-input-regression-fixed --latch-only"
WAND_INPUT_CAPTURE="$TMP/fixed-latch.txt" "$TMP/wand-input-regression-fixed" --latch-only

echo "command: WAND_INPUT_CAPTURE=$TMP/restored-latch.txt $TMP/wand-input-regression-restored --latch-only"
set +e
WAND_INPUT_CAPTURE="$TMP/restored-latch.txt" "$TMP/wand-input-regression-restored" --latch-only > "$TMP/restored.out" 2> "$TMP/restored.err"
restored_code=$?
set -e
echo "exit: $restored_code"
cat "$TMP/restored.out"
if [[ -s "$TMP/restored.err" ]]; then cat "$TMP/restored.err" >&2; fi
if [[ $restored_code -eq 0 ]]; then
  echo "sensitivity proof failed: restored held-only guard did not fail the latch check"
  exit 1
fi
if ! grep -q "LATCH_CHECK fail: next report re-pressed the hotkey while Siri was still down" "$TMP/restored.out"; then
  echo "sensitivity proof failed: restored copy failed for a different reason"
  exit 1
fi
echo "ok: restored held-only guard fails the latch check"

rm -f "$HOME/Library/Preferences/dev.vibest.wand.input-regression.plist" \
  "$HOME/Library/Preferences/wand-input-regression-fixed.plist" \
  "$HOME/Library/Preferences/wand-input-regression-restored.plist"

echo "command: swift build --product Wand"
swift build --product Wand
echo "hardware gap: HID delivery during a real menu track was not run"
echo "PASS run-wand-input-scheduling-regression"
