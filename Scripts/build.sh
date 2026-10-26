#!/bin/bash
# Assembles build/Wand.app: menu-bar app + root helper (SMAppService daemon) + HAL driver.
#   Scripts/build.sh            build only
#   Scripts/build.sh --install  also copy to /Applications/Wand.app and relaunch it (no sudo:
#                               the helper installs the driver; the daemon is registered by the app)
#   Scripts/package-local.sh    verify and zip a local archive (does not install or upload)
# Signing: uses the local "Wand Development" certificate when the login keychain has one (see
# Docs/design.md, decision 6), otherwise ad-hoc. A stable identity keeps Login Items and
# Accessibility approvals valid across rebuilds; ad-hoc signatures change on every build.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/signing.sh

APP=build/Wand.app
# Floor matches Packaging/Info.plist. arch -arm64 so a Rosetta shell cannot emit x86_64.
MINOS=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Packaging/Info.plist)
export MACOSX_DEPLOYMENT_TARGET="$MINOS"
bash Vendor/Opus/build.sh      # vendored arm64 static libopus; no-op once built
arch -arm64 swift build -c release   # SwiftPM honours only one --product, so build every product
bash Scripts/build-driver.sh

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchDaemons"
cp .build/release/Wand "$APP/Contents/MacOS/Wand"
cp .build/release/wand-helper "$APP/Contents/MacOS/wand-helper"
cp Packaging/Info.plist "$APP/Contents/Info.plist"
# Source version stays 0.1.0 / 1. The commit stamp is how a local zip is identified later.
COMMIT=$(git rev-parse --short=12 HEAD 2>/dev/null || echo nogit)
DIRTY=$(git status --porcelain --untracked-files=no 2>/dev/null || true)
[[ -z "$DIRTY" ]] || COMMIT="${COMMIT}-dirty"
/usr/libexec/PlistBuddy -c "Add :WandSourceCommit string ${COMMIT}" "$APP/Contents/Info.plist"
cp -R Packaging/Localization/*.lproj "$APP/Contents/Resources/"     # English source + translations
cp Packaging/dev.vibest.wand.helper.plist "$APP/Contents/Library/LaunchDaemons/"
ditto build/Wand.driver "$APP/Contents/Resources/Wand.driver"

# Re-signing changes the helper's bytes even when its code did not change; the app then sees a
# "different" helper and re-registers the daemon. Reuse the last signed copy while the build is unchanged.
HELPER_HASH=$(shasum -a 256 .build/release/wand-helper | cut -d' ' -f1)
if [[ -f build/wand-helper.signed && "$(cat build/wand-helper.hash 2>/dev/null)" == "$HELPER_HASH:$CODESIGN_IDENTITY" ]]; then
    cp build/wand-helper.signed "$APP/Contents/MacOS/wand-helper"
    echo "helper unchanged (reusing signed copy)"
else
    codesign --force --sign "$CODESIGN_IDENTITY" --identifier dev.vibest.wand.helper "$APP/Contents/MacOS/wand-helper"
    cp "$APP/Contents/MacOS/wand-helper" build/wand-helper.signed
    echo "$HELPER_HASH:$CODESIGN_IDENTITY" > build/wand-helper.hash
fi
codesign --force --sign "$CODESIGN_IDENTITY" --identifier dev.vibest.wand "$APP"
codesign --verify --strict --deep "$APP"
echo "built $APP (signed with: $CODESIGN_IDENTITY, commit: $COMMIT)"

if [[ "${1:-}" == "--install" ]]; then
    pkill -x Wand 2>/dev/null || true
    rm -rf /Applications/Wand.app      # a plain ditto would keep stale binaries from older bundles
    ditto "$APP" /Applications/Wand.app
    open /Applications/Wand.app
    echo "installed /Applications/Wand.app"
    echo "If the helper binary changed, choose 重新注册后台服务 in the menu so launchd reloads it."
fi
