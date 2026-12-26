// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "FocusLock",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "FocusLockCore", targets: ["FocusLockCore"]),
        .executable(name: "FocusLock", targets: ["FocusLockApp"]),
        .executable(name: "FocusLockCoreSelfTest", targets: ["FocusLockCoreSelfTest"])
    ],
    targets: [
        .target(
            name: "FocusLockCore",
            path: "Sources/FocusLockCore",
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon")
            ]
        ),
        .executableTarget(
            name: "FocusLockApp",
            dependencies: ["FocusLockCore"],
            path: "Sources/FocusLockApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Foundation"),
                .linkedFramework("ApplicationServices")
            ]
        ),
        .executableTarget(
            name: "FocusLockCoreSelfTest",
            dependencies: ["FocusLockCore"],
            path: "Sources/FocusLockCoreSelfTest"
        )
    ]
)
