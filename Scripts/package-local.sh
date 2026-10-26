#!/bin/bash
# Local archive only. Builds Wand.app, checks it, and writes build/Wand-<version>-<commit>.zip.
# Does not install, register the helper, notarize, or upload. The zip is gitignored; do not
# commit it or attach it to GitHub, releases, or CI artifacts.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# -ne 0 ]]; then
    echo "usage: bash Scripts/package-local.sh" >&2
    exit 1
fi

ZIP=""
STAGE=""
die() {
    echo "package-local: $*" >&2
    [[ -n "$ZIP" ]] && rm -f "$ZIP"
    [[ -n "$STAGE" ]] && rm -rf "$STAGE"
    exit 1
}
trap '[[ -n "$STAGE" ]] && rm -rf "$STAGE"' EXIT

bash Scripts/build.sh

APP=build/Wand.app
HELPER="$APP/Contents/MacOS/wand-helper"
DRIVER="$APP/Contents/Resources/Wand.driver/Contents/MacOS/Wand"
[[ -x "$APP/Contents/MacOS/Wand" && -x "$HELPER" && -x "$DRIVER" ]] || die "app, helper or driver missing"
[[ -f "$APP/Contents/Library/LaunchDaemons/dev.vibest.wand.helper.plist" ]] || die "helper launchd plist missing"
[[ -d "$APP/Contents/Resources/en.lproj" && -d "$APP/Contents/Resources/zh-Hans.lproj" ]] || die "localization missing"

norm() {
    local v="$1"
    while [[ "$v" == *.0 ]]; do v="${v%.0}"; done
    printf '%s' "$v"
}
# Read the whole tool output. An early awk/grep exit plus pipefail is SIGPIPE (141).
build_info() { xcrun vtool -show-build "$1"; }
field() { awk -F= -v key="$1" '$0 ~ "^" key "=" && !seen {print substr($0, length(key) + 2); seen=1}'; }
minos_of() { printf '%s\n' "$1" | awk '/minos / && !seen {print $2; seen=1}'; }

APP_MIN=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")
DRV_MIN=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Resources/Wand.driver/Contents/Info.plist")
[[ "$APP_MIN" == "$DRV_MIN" ]] || die "minimum system version differs (app $APP_MIN, driver $DRV_MIN)"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
BUILD_N=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")
COMMIT=$(/usr/libexec/PlistBuddy -c 'Print :WandSourceCommit' "$APP/Contents/Info.plist")
[[ "$VERSION" =~ ^[0-9A-Za-z._+-]+$ && "$COMMIT" =~ ^[0-9A-Za-z._+-]+$ ]] || die "version is not identifiable ($VERSION / $COMMIT)"
[[ -n "$BUILD_N" ]] || die "CFBundleVersion missing"

expect_binary() {
    local bin="$1" arch info min
    arch=$(lipo -archs "$bin")
    [[ "$arch" == "arm64" ]] || die "$bin is '$arch', want arm64"
    info=$(build_info "$bin")
    min=$(minos_of "$info")
    [[ "$(norm "$min")" == "$(norm "$APP_MIN")" ]] || die "$bin minos is '$min', want $APP_MIN"
    [[ "$info" == *"platform MACOS"* ]] || die "$bin is not a macOS binary"
}
cdhash_of() {
    local sig
    sig=$(codesign -dvvv "$1" 2>&1 || true)
    printf '%s\n' "$sig" | field CDHash
}

expect_binary "$APP/Contents/MacOS/Wand"
expect_binary "$HELPER"
expect_binary "$DRIVER"
codesign --verify --strict --deep "$APP" || die "signature check failed"
SIGINFO=$(codesign -dvv "$APP" 2>&1 || true)
IDENTITY=$(printf '%s\n' "$SIGINFO" | field Authority)
[[ -n "$IDENTITY" ]] || IDENTITY=$(printf '%s\n' "$SIGINFO" | field Signature)
[[ -z "$IDENTITY" && "$SIGINFO" == *adhoc* ]] && IDENTITY=adhoc
[[ -n "$IDENTITY" ]] || die "could not read signing identity"
BEFORE=$(cdhash_of "$APP")
[[ -n "$BEFORE" ]] || die "could not read signature hash"

ZIP="build/Wand-${VERSION}-${COMMIT}.zip"
/usr/bin/ditto -c -k --keepParent "$APP" "$ZIP" || die "ditto failed"
STAGE=$(mktemp -d "${PWD}/build/package-verify.XXXXXX")
/usr/bin/ditto -x -k "$ZIP" "$STAGE" || die "ditto extract failed"
codesign --verify --strict --deep "$STAGE/Wand.app" || die "extracted bundle failed signature check"
AFTER=$(cdhash_of "$STAGE/Wand.app")
[[ "$BEFORE" == "$AFTER" ]] || die "zip did not preserve the signature ($BEFORE -> $AFTER)"
# Nested signatures must survive too; the outer hash alone can hide a stripped helper or driver.
[[ "$(cdhash_of "$HELPER")" == "$(cdhash_of "$STAGE/Wand.app/Contents/MacOS/wand-helper")" ]] || die "zip changed the helper signature"
[[ "$(cdhash_of "$DRIVER")" == "$(cdhash_of "$STAGE/Wand.app/Contents/Resources/Wand.driver/Contents/MacOS/Wand")" ]] || die "zip changed the driver signature"

SHA=$(shasum -a 256 "$ZIP" | awk '{print $1}')
[[ "$SHA" =~ ^[0-9a-f]{64}$ ]] || die "could not hash the zip"
NOTE="build/Wand-${VERSION}-${COMMIT}.txt"
cat > "$NOTE" <<EOF
version=$VERSION
build=$BUILD_N
commit=$COMMIT
arch=arm64
minos=$APP_MIN
identity=$IDENTITY
cdhash=$BEFORE
zip=$ZIP
sha256=$SHA
note=Local test build. Not notarized. Do not commit or upload this zip to GitHub, releases, or CI artifacts.
EOF

echo "local package: $ZIP"
echo "version $VERSION ($BUILD_N) commit $COMMIT arm64 macOS $APP_MIN"
echo "signed with: $IDENTITY"
echo "sha256: $SHA"
echo "local test build; not notarized; do not upload this zip"
