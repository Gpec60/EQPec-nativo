// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "Tersite",
    platforms: [.macOS(.v11)],
    targets: [
        .target(name: "TersCore", path: "Sources/TersCore", cxxSettings: [.unsafeFlags(["-O3"])]),
        .executableTarget(name: "Tersite", dependencies: ["TersCore"], path: "Sources/Tersite",
                          linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("AVFoundation")]),
    ],
    cxxLanguageStandard: .cxx17
)
