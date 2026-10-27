# Wand

Use an Apple TV Siri Remote (3rd generation, A2854) as a real-time microphone on a Mac. Hold the
Siri button and any app that can pick an input device, such as Wispr Flow, hears you through the
virtual input **Wand**. Every other button can type a key or a shortcut. One download, one
administrator approval, one Accessibility grant, then nothing to do.

All code is original (no GPL code reused). Design and inter-process contracts: `Docs/design.md`.

## Components

| Target | Kind | Role |
|---|---|---|
| `WandApp` → `Wand.app` | app window (SwiftUI) + menu bar | remote drawing with live key highlights and keycap callouts, setup checklist, in-app pairing, per-button key mapping (presets or recorded shortcuts, auto-repeat), dictation hotkey while Siri is held, sound check recorder |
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

1. Launch Wand. The window explains each step before asking. Approve the helper under **Login Items & Extensions** (password once).
2. The helper, as root, enables HCI live traces, installs the driver and starts capturing. Approval and a ready “Wand” microphone are separate: the checklist stays checked once allowed, and says so if the microphone is still starting.
3. Allow Accessibility from that step (used to hold the dictation hotkey). Wand does not stack this prompt with Login Items at launch.
4. To pair, hold Back + Volume Up for 5 s, then click **Start Pairing**. If Bluetooth is off or denied, that step opens Settings and can be tried again without relaunching.
5. In your dictation app, pick **Wand** as the microphone and set push-to-talk to the same key as Siri in Wand. If Siri is set to send nothing, no shortcut key is used. Wand cannot do this step for you.

## Using it

- **Hold Siri** to talk: the remote streams your voice to the Wand microphone and Wand holds the
  dictation shortcut (fn by default) at the same time. The remote only listens while Siri is held.
- **Default buttons**

  | Button | Sends | Button | Sends |
  |---|---|---|---|
  | Select | Return | Power | Esc |
  | Back | Delete | TV | Tab |
  | Ring up / down / left / right | arrow keys | Mute | Shift + Tab |
  | Play / Pause | Space | Volume + / − | Page Up / Page Down |

  Click any button in the window to change it: pick a common key, record any shortcut, or clear it.
  Held buttons repeat at the system keyboard repeat rate. Mapped volume, mute, play and power
  buttons no longer trigger their system action; cleared ones do.
- **Sound Check**: turn on **Record**, hold Siri and talk; each take becomes a clip you can play,
  save, drag out or delete. While recording is on, the remote sends no keys.
- The UI is in English, with Simplified Chinese when that is the system language.

## Where things are stored

| What | Where |
|---|---|
| Settings (mappings, Siri key) | `~/Library/Preferences/dev.vibest.wand.plist` |
| Sound Check clips (last 10) | `~/Library/Application Support/Wand/Recordings/` |
| App log | `~/Library/Logs/Wand/app.log` |
| Helper status / log | `/Library/Application Support/Wand/status.json`, `/Library/Logs/Wand/` |
| Virtual microphone driver | `/Library/Audio/Plug-Ins/HAL/Wand.driver` |

Nothing is uploaded anywhere.

License: not yet decided; see `Docs/design.md`.
