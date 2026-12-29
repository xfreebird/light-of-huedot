// swift-tools-version:5.9
// Light of Huedot for Linux: GTK 4 and libadwaita through their C API, no wrapper packages.
//
// The engine is the iOS app's: the files under Sources/LightOfDot/Shared and Tests/LightOfDotTests/Shared are
// links into ../ios, so a show plays the same here as there. What Linux does differently is beside them.
//
// Fedora: sudo dnf install libadwaita-devel libsoup3-devel libsecret-devel pulseaudio-libs-devel zlib-devel \
//         gstreamer1-devel gstreamer1-plugins-base-devel
// Ubuntu: sudo apt install libadwaita-1-dev libsoup-3.0-dev libsecret-1-dev libpulse-dev zlib1g-dev \
//         libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev
import PackageDescription

let package = Package(
    name: "LightOfHuedot",
    products: [
        .executable(name: "lightofhuedot", targets: ["lightofhuedot"]),
    ],
    targets: [
        // GTK 4 and libadwaita 1.x (pkg-config pulls in gtk4, gio, glib, pango, cairo).
        .systemLibrary(
            name: "CAdwaita",
            pkgConfig: "libadwaita-1",
            providers: [.apt(["libadwaita-1-dev"]), .yum(["libadwaita-devel"])]
        ),
        // libsoup 3: HTTPS to the bridge, where the app decides itself which certificate it accepts.
        .systemLibrary(
            name: "CSoup",
            pkgConfig: "libsoup-3.0",
            providers: [.apt(["libsoup-3.0-dev"]), .yum(["libsoup3-devel"])]
        ),
        // libsecret: the bridge's key in the Secret Service (GNOME Keyring, KWallet).
        .systemLibrary(
            name: "CLibSecret",
            pkgConfig: "libsecret-1",
            providers: [.apt(["libsecret-1-dev"]), .yum(["libsecret-devel"])]
        ),
        // PulseAudio's simple API, which PipeWire answers too: what the Live Sound show hears.
        .systemLibrary(
            name: "CPulse",
            pkgConfig: "libpulse-simple",
            providers: [.apt(["libpulse-dev"]), .yum(["pulseaudio-libs-devel"])]
        ),
        // zlib: a show in a link is packed with raw DEFLATE.
        .systemLibrary(
            name: "CZlib",
            pkgConfig: "zlib",
            providers: [.apt(["zlib1g-dev"]), .yum(["zlib-devel"])]
        ),
        // GStreamer: what turns the audio file of a show into sound.
        .systemLibrary(
            name: "CGStreamer",
            pkgConfig: "gstreamer-app-1.0",
            providers: [
                .apt(["libgstreamer1.0-dev", "libgstreamer-plugins-base1.0-dev"]),
                .yum(["gstreamer1-devel", "gstreamer1-plugins-base-devel"]),
            ]
        ),
        // The few sums the shared sound analysis asks Apple's Accelerate for, under the same names, so that
        // file is shared as it is. Always optimised: as loops in a debug build they are far too slow.
        .target(name: "Accelerate", cSettings: [.unsafeFlags(["-O2"])]),
        // Small pieces in C, for what the C libraries do not offer to Swift: a widget class, and the
        // computer's going to sleep (see their headers).
        .target(name: "CHuedot", dependencies: ["CAdwaita"]),
        // The two ends of a show's sound on GStreamer, in C because most of its calls are variadic.
        .target(name: "CHuedotSound", dependencies: ["CGStreamer"]),
        // The app. It has the iOS app's module name, so the shared tests import it as they are.
        .target(
            name: "LightOfDot",
            dependencies: ["Accelerate", "CAdwaita", "CGStreamer", "CHuedot", "CHuedotSound", "CSoup", "CLibSecret", "CPulse", "CZlib"]
        ),
        // The program itself: it only starts the app.
        .executableTarget(name: "lightofhuedot", dependencies: ["LightOfDot"]),
        .testTarget(name: "LightOfDotTests", dependencies: ["LightOfDot"]),
    ],
    swiftLanguageVersions: [.v5]
)
