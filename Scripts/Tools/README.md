# Development tools

Plain `swiftc` tools that never ship in the app.

## Driver loopback test (no remote needed)

```bash
cd ~/Code/wand
# Producer: 440 Hz tone into the shared ring, 20 ms bursts, active flag set.
clang -O2 -c -I Sources/CAudioRing/include Sources/CAudioRing/AudioRing.c -o build/AudioRing.o
swiftc -O -import-objc-header Sources/CAudioRing/include/AudioRing.h \
    Scripts/Tools/ToneWriter.swift build/AudioRing.o -o build/ToneWriter
# Consumer: record from "Wand" and report RMS/peak.
swiftc -O Scripts/Tools/RecordInput.swift -o build/RecordInput

build/ToneWriter 5 &  build/RecordInput build/tone.wav 4
```

Expected with the driver installed: `rms` around 0.21 (0.3 amplitude sine), `peak` 0.30. Without a producer
or with `active=0` the device delivers silence (`rms=0`). Recording needs the microphone permission for
the terminal application; a denied permission also looks like silence.

## Privileged development install

`Scripts/install-dev.sh` (sudo) installs the driver and runs the release helper for a bounded time
when the full app bundle is not wanted.
