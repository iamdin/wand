#!/bin/sh
# Identity of the bundled HAL driver, without installing it or talking to coreaudiod.
#   Tests/run-driver-signature-identity-regression.sh
set -eu
cd "$(dirname "$0")/.."

if grep -n -E 'CoreAudioDevices|isPresent|restartCoreAudio' Sources/WandHelper/main.swift; then
    echo "FAIL helper startup still probes the HAL or restarts coreaudiod itself" >&2
    exit 1
fi

swiftc -parse-as-library -o /tmp/wand-driver-signature-identity \
    Tests/DriverSignatureIdentityRegression.swift \
    Sources/WandHelper/DriverInstaller.swift
/tmp/wand-driver-signature-identity
