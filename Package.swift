// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ADKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DiskGuardAtomic", targets: ["DiskGuardAtomic"]),
        .library(name: "LaunchDiagnostics", targets: ["LaunchDiagnostics"]),
        .library(name: "ADCore", targets: ["ADCore"]),
        .library(name: "ADUI", targets: ["ADUI"]),
        .library(name: "ADTestSupport", targets: ["ADTestSupport"]),
    ],
    targets: [
        .target(name: "DiskGuardAtomic"),
        .target(name: "LaunchDiagnostics"),
        .target(
            name: "ADCore",
            dependencies: ["DiskGuardAtomic"]
        ),
        .target(
            name: "ADUI",
            dependencies: ["ADCore"]
        ),
        .target(name: "ADTestSupport"),
        .testTarget(
            name: "ADCoreTests",
            dependencies: ["ADCore", "ADTestSupport"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
