// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "EQPec",
    platforms: [.macOS(.v11)],
    targets: [
        .target(
            name: "EQCore",
            path: "Sources/EQCore",
            cxxSettings: [.unsafeFlags(["-O3"])],
            linkerSettings: [.linkedFramework("CoreAudio")]
        ),
        .executableTarget(
            name: "EQPec",
            dependencies: ["EQCore"],
            path: "Sources/EQPec",
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("CoreAudio"), .linkedFramework("AVFoundation")]
        ),
    ],
    cxxLanguageStandard: .cxx17
)
