#!/bin/bash
# Sourced by the build scripts. Picks the signing identity: $CODESIGN_IDENTITY if set, else the
# local "Wand Development" certificate when present, else "-" (ad-hoc).
if [[ -z "${CODESIGN_IDENTITY:-}" ]]; then
    if security find-identity -v -p codesigning 2>/dev/null | grep -q '"Wand Development"'; then
        CODESIGN_IDENTITY="Wand Development"
    else
        CODESIGN_IDENTITY="-"
    fi
fi
export CODESIGN_IDENTITY
