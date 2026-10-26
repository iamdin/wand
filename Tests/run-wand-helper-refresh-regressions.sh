#!/bin/sh
# Standalone checks for helper-hash evidence and unchanged AppState publication.
# Not a SwiftPM target. From the repo root:
#   Tests/run-wand-helper-refresh-regressions.sh
set -eu
cd "$(dirname "$0")/.."

swiftc -parse-as-library -o /tmp/wand-helper-outdated-regression \
  Tests/WandHelperOutdatedHashRegression.swift \
  Sources/WandApp/Helper/HelperStatus.swift
/tmp/wand-helper-outdated-regression

swiftc -parse-as-library -o /tmp/wand-refresh-publication-regression \
  Tests/WandRefreshUnchangedPublicationRegression.swift \
  Sources/WandApp/Window/AppState.swift \
  Sources/WandApp/Remote/RemoteButton.swift
/tmp/wand-refresh-publication-regression

echo "wand helper/refresh regressions ok"
