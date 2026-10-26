# Wand

Use an Apple TV Siri Remote (3rd generation, A2854) as a real-time microphone on a Mac. Hold the
Siri button and any app that can pick an input device, such as Wispr Flow, hears you through the
virtual input **Wand**. One download, one administrator approval, one Accessibility grant,
then nothing to do.

All code is original (no GPL code reused). Design and inter-process contracts: `Docs/design.md`.

## Components

| Target | Kind | Role |
|---|---|---|
| `WandApp` → `Wand.app` | app window (SwiftUI) + menu bar | interactive remote drawing with live key highlights, first-run setup checklist, in-app pairing, per-button key mapping, dictation hotkey while Siri is held |
| `WandHelper` → `wand-helper` | root LaunchDaemon | enables live HCI, streams bluetoothd's packet logger, decodes the remote's Opus voice, writes PCM into a shared ring, installs the driver |
| `WandCore` | library | HCI stream client, PacketLogger record parser, Opus decoder (unit-tested) |
| `CAudioRing` | C | shared-memory ring, the only contract between helper and driver |
| `Driver/` → `Wand.driver` | CoreAudio HAL plug-in (C) | publishes the "Wand" input device, reads the ring |

## Layout

```
Package.swift            SwiftPM manifest (app, helper, core, C ring, tests)
Sources/
  WandApp/               app, grouped by responsibility (Window, Mapping, Dictation, Helper, Pairing, Remote, Permissions)
  WandHelper/            root daemon
  WandCore/              capture + decode library
  CAudioRing/            shared ring (C)
  COpus/                 module map for the vendored libopus
Tests/WandCoreTests/
Driver/                  HAL plug-in source + Info.plist (built by Scripts/build-driver.sh)
Packaging/               Wand.app Info.plist and the daemon launchd plist
Vendor/Opus/             build.sh fetches opus 1.6.1 and builds a static arm64 library
Scripts/                 build.sh (assemble the app), build-driver.sh, install-dev.sh, Tools/
Docs/                    design notes
```

## Build

```bash
bash Scripts/build.sh            # build/Wand.app (runs Vendor/Opus/build.sh once, swift build, driver)
bash Scripts/build.sh --install  # also copy to /Applications and launch
swift test
```

Requirements: Apple Silicon Mac, macOS 13+, Xcode command line tools. No Homebrew packages are needed to build or run.
Signing: the scripts use a local self-signed "Wand Development" certificate if the login keychain has one
(stable identity across rebuilds, so approvals survive); otherwise they sign ad-hoc.

## First run

1. Launch Wand. It registers the helper; approve it under **Login Items & Extensions** (password once).
2. The helper, as root, enables HCI live traces, installs the driver and starts capturing.
3. Grant Accessibility when asked (used to hold the dictation hotkey).
4. The Wand window walks through every step; to pair, hold Back + Volume Up for 5 s, then click **开始配对**.
5. Pick **Wand** as the microphone in your dictation app.

License: not yet decided; see `Docs/design.md`.
