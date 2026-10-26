#!/bin/bash
# Builds a static arm64 libopus from the official release tarball so neither building nor running
# Wand depends on Homebrew. Wand targets Apple Silicon only; add x86_64 to ARCHS for a universal build. Output: Vendor/Opus/lib/libopus.a and
# Vendor/Opus/include/opus/*.h (both git-ignored; run this once per clone).
set -euo pipefail
cd "$(dirname "$0")"

VERSION=1.6.1
URL="https://ftp.osuosl.org/pub/xiph/releases/opus/opus-$VERSION.tar.gz"
SHA256=6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1
MIN_MACOS=13.0

if [[ -f lib/libopus.a && -f include/opus/opus.h && "$(cat lib/.version 2>/dev/null)" == "$VERSION" ]]; then
    echo "libopus $VERSION already built"; exit 0
fi

mkdir -p src lib include
TARBALL="src/opus-$VERSION.tar.gz"
[[ -f "$TARBALL" ]] || curl -fsSL "$URL" -o "$TARBALL"
echo "$SHA256  $TARBALL" | shasum -a 256 -c -
rm -rf "src/opus-$VERSION"
tar -xzf "$TARBALL" -C src

ARCHS=(arm64)
SLICES=()
for ARCH in "${ARCHS[@]}"; do
    BUILD="src/build-$ARCH"
    rm -rf "$BUILD"; mkdir -p "$BUILD"
    (
        cd "$BUILD"
        "../opus-$VERSION/configure" --host="$ARCH-apple-darwin" \
            --disable-shared --enable-static --disable-doc --disable-extra-programs \
            CC="clang -arch $ARCH -mmacosx-version-min=$MIN_MACOS" \
            CFLAGS="-O2" >configure.log
        make -j"$(sysctl -n hw.ncpu)" >make.log
    )
    SLICES+=("$BUILD/.libs/libopus.a")
done
lipo -create "${SLICES[@]}" -output lib/libopus.a
rm -rf include/opus; mkdir -p include/opus
cp "src/opus-$VERSION/include/"*.h include/opus/
cp "src/opus-$VERSION/COPYING" lib/LICENSE
echo "$VERSION" > lib/.version
lipo -info lib/libopus.a
