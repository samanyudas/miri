// swift-tools-version: 6.2
import PackageDescription

// A warning fails the build here and in CI, so warnings never pile up unread.
let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]
let isolation: [SwiftSetting] = strict + [.defaultIsolation(MainActor.self)]

let package = Package(
    name: "Miri",
    platforms: [.macOS("15.0")],
    products: [
        .executable(name: "Miri", targets: ["Miri"]),
        // Named `MiriCLI` rather than `miri` so case-insensitive APFS never collides with `Miri` in `.build/`.
        // `scripts/build-app.sh` installs it as `Contents/Resources/bin/miri`.
        .executable(name: "MiriCLI", targets: ["MiriCLI"]),
        .executable(name: "AXFixture", targets: ["AXFixture"]),
    ],
    targets: [
        .target(name: "MiriCore", swiftSettings: strict),
        .binaryTarget(name: "Sparkle", path: "vendor/Sparkle.xcframework"),
        .executableTarget(
            name: "Miri",
            dependencies: ["MiriCore", "Sparkle"],
            swiftSettings: isolation),
        .executableTarget(
            name: "MiriCLI",
            dependencies: ["MiriCore"],
            swiftSettings: strict),
        .executableTarget(name: "AXFixture", swiftSettings: isolation),
        .testTarget(name: "MiriTests", dependencies: ["Miri", "MiriCore"], swiftSettings: isolation),
        .testTarget(name: "MiriCoreTests", dependencies: ["MiriCore"], swiftSettings: strict),
    ]
)
