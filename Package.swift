// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Nabbo",
    platforms: [.macOS(.v26)],
    targets: [
        // Clips, ordering, tags, encrypted storage and the CopyQ import. No UI.
        .target(name: "NabboCore"),
        .target(name: "NabboUI", dependencies: ["NabboCore"],
                swiftSettings: [.defaultIsolation(MainActor.self)]),
        // The app. scripts/build-app.sh wraps it in a bundle.
        .executableTarget(name: "Nabbo", dependencies: ["NabboUI"],
                          swiftSettings: [.defaultIsolation(MainActor.self)]),
        // Developer checks: a trial CopyQ import, and a picture of the popup.
        .executableTarget(name: "nabbo-check", dependencies: ["NabboCore", "NabboUI"],
                          swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "NabboCoreTests", dependencies: ["NabboCore"]),
        .testTarget(name: "NabboUITests", dependencies: ["NabboCore", "NabboUI"],
                    swiftSettings: [.defaultIsolation(MainActor.self)]),
    ]
)
