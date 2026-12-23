// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Nabbo",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1"),
    ],
    targets: [
        // Clips, ordering, tags, encrypted storage and the CopyQ import. No UI.
        .target(name: "NabboCore"),
        .target(name: "NabboUI", dependencies: ["NabboCore", "Sparkle"],
                swiftSettings: [.defaultIsolation(MainActor.self)]),
        // The app. scripts/build-app.sh wraps it in a bundle.
        .executableTarget(name: "Nabbo", dependencies: ["NabboUI"],
                          swiftSettings: [.defaultIsolation(MainActor.self)],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        // Developer checks: a trial CopyQ import, and a picture of the popup.
        .executableTarget(name: "nabbo-check", dependencies: ["NabboCore", "NabboUI"],
                          swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "NabboCoreTests", dependencies: ["NabboCore"]),
        .testTarget(name: "NabboUITests", dependencies: ["NabboCore", "NabboUI", "Sparkle"],
                    swiftSettings: [.defaultIsolation(MainActor.self)]),
    ]
)
