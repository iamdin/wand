// swift-tools-version: 5.9
import PackageDescription

// libopus (BSD) is built from the official tarball by Vendor/Opus/build.sh into a universal static
// library, so neither building nor running Wand depends on Homebrew. Run that script once per clone.
let opusStaticLibrary = Context.packageDirectory + "/Vendor/Opus/lib/libopus.a"

let package = Package(
    name: "Wand",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "WandCore", targets: ["WandCore"]),
        // Root LaunchDaemon; the product name is the binary name launchd runs (see Packaging/).
        .executable(name: "wand-helper", targets: ["WandHelper"]),
        // Menu-bar app executable, copied into Wand.app/Contents/MacOS by Scripts/build.sh.
        .executable(name: "Wand", targets: ["WandApp"]),
    ],
    targets: [
        .systemLibrary(name: "COpus"),
        // Shared-memory audio ring: written by the helper, read by the HAL driver (Driver/).
        .target(name: "CAudioRing"),
        // Capture and decode: bluetoothd packet-logger client, PacketLogger record parser, Opus decoder.
        .target(name: "WandCore", dependencies: ["COpus"],
                linkerSettings: [.unsafeFlags([opusStaticLibrary])]),
        .executableTarget(name: "WandHelper", dependencies: ["WandCore", "CAudioRing"]),
        // Talks to the helper only through its status file, so it depends on nothing above.
        .executableTarget(name: "WandApp"),
        .testTarget(name: "WandCoreTests", dependencies: ["WandCore", "CAudioRing"]),
    ]
)
