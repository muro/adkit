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
        .library(name: "ADLicense", targets: ["ADLicense"]),
        .library(name: "ADLicenseSigner", targets: ["ADLicenseSigner"]),
        .library(name: "ADTestSupport", targets: ["ADTestSupport"]),
        .executable(name: "license-tool", targets: ["license-tool"]),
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
        .target(name: "ADLicense"),
        .target(
            name: "ADLicenseSigner",
            dependencies: ["ADLicense"]
        ),
        .executableTarget(
            name: "license-tool",
            dependencies: ["ADLicense", "ADLicenseSigner"]
        ),
        .target(name: "ADTestSupport"),
        .testTarget(
            name: "ADCoreTests",
            dependencies: ["ADCore", "ADTestSupport"]
        ),
        .testTarget(
            name: "ADLicenseTests",
            dependencies: ["ADLicense", "ADLicenseSigner", "ADTestSupport"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
