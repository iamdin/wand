#!/bin/sh
# Pairing cancel/restart regression. Builds a fake CoreBluetooth module in a temp directory and
# compiles the unchanged production source against it. The test executable must not link the
# system framework. Fixed source must pass; copies missing delegate assignment or timeout attempt
# invalidation must fail.
set -eu
cd "$(dirname "$0")/.."
root=$(pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

swiftc -emit-module -emit-library \
  -module-name CoreBluetooth \
  -emit-module-path "$tmp/CoreBluetooth.swiftmodule" \
  -module-cache-path "$tmp/cache" \
  -o "$tmp/libCoreBluetooth.dylib" \
  "$root/Tests/PairingSupport/CoreBluetooth.swift"

compile() {
  swiftc -I "$tmp" -L "$tmp" -lCoreBluetooth \
    -module-cache-path "$tmp/cache" \
    -o "$2" \
    "$root/Sources/WandApp/Localization.swift" \
    "$root/Sources/WandApp/AppLog.swift" \
    "$1" \
    "$root/Tests/RemotePairingCancelRestartRegression.swift"
}

assert_fake_link() {
  links=$(otool -L "$1")
  if printf '%s\n' "$links" | grep -F 'CoreBluetooth.framework' >/dev/null; then
    echo "FAIL: $1 links CoreBluetooth.framework" >&2
    printf '%s\n' "$links" >&2
    exit 1
  fi
  if ! printf '%s\n' "$links" | grep -F 'libCoreBluetooth.dylib' >/dev/null; then
    echo "FAIL: $1 did not link the fake CoreBluetooth module" >&2
    printf '%s\n' "$links" >&2
    exit 1
  fi
}

mutate() {
  python3 - "$root/Sources/WandApp/Pairing/RemotePairing.swift" "$1" "$2" << 'PY'
import pathlib, sys
src, dst, kind = sys.argv[1:]
text = pathlib.Path(src).read_text()
if kind == "delegate":
    old = "        peripheral.delegate = self\n"
    new = ""
elif kind == "attempt":
    old = """        let attempt = self.attempt
        let fire = { [weak self] in
            guard let self, self.attempt == attempt else { return }
            body(self)
        }
"""
    new = """        let fire = { [weak self] in
            guard let self else { return }
            body(self)
        }
"""
else:
    sys.exit(f"unknown mutation {kind}")
if old not in text:
    sys.exit(f"mutation {kind} did not find its target line")
pathlib.Path(dst).write_text(text.replace(old, new, 1))
PY
}

expect_fail() {
  if "$1" >"$1.out" 2>"$1.err"; then
    echo "FAIL: $2 was not detected" >&2
    cat "$1.out" "$1.err" >&2
    exit 1
  fi
  echo "detected $2: $(head -1 "$1.err")"
}

compile "$root/Sources/WandApp/Pairing/RemotePairing.swift" "$tmp/pass"
assert_fake_link "$tmp/pass"
echo "linked: $(otool -L "$tmp/pass" | grep -F libCoreBluetooth.dylib)"
"$tmp/pass"

mutate "$tmp/no-delegate.swift" delegate
compile "$tmp/no-delegate.swift" "$tmp/no-delegate"
assert_fake_link "$tmp/no-delegate"
expect_fail "$tmp/no-delegate" "missing peripheral.delegate = self"

mutate "$tmp/no-attempt.swift" attempt
compile "$tmp/no-attempt.swift" "$tmp/no-attempt"
assert_fake_link "$tmp/no-attempt"
expect_fail "$tmp/no-attempt" "missing timeout attempt invalidation"
