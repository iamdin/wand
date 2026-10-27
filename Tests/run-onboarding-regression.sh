#!/bin/sh
# Setup-state, recovery, and localization checks. Not a SwiftPM target.
#   Tests/run-onboarding-regression.sh
set -eu
cd "$(dirname "$0")/.."

python3 - << 'PY'
import pathlib, re
text = pathlib.Path("Sources/WandApp/AppDelegate.swift").read_text()
match = re.search(r"func applicationDidFinishLaunching[\s\S]*?\n    \}", text)
if not match:
    raise SystemExit("FAIL: applicationDidFinishLaunching not found")
body = match.group(0)
for banned in ("requestIfNeeded", "DaemonService.register()", "openSystemSettingsLoginItems"):
    if banned in body:
        raise SystemExit(f"FAIL: launch still stacks permission prompts via {banned}")
print("launch does not stack permission prompts")
PY

swiftc -parse-as-library -o /tmp/wand-onboarding-regression \
  Tests/OnboardingRegression.swift \
  Sources/WandApp/Window/Onboarding.swift
/tmp/wand-onboarding-regression "$(pwd)"
