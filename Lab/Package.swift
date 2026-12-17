// swift-tools-version: 6.0
import Foundation
import PackageDescription

// The lab has its own package so a normal Shift build never downloads or links ORT.
let runtime = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../build/lab-assets/onnxruntime-osx-arm64-1.23.2").standardized.path

let package = Package(
    name: "ShiftLab",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "Shift", path: "..")],
    targets: [
        .target(name: "ORTBridge",
                cxxSettings: [.unsafeFlags(["-I", runtime + "/include"])],
                linkerSettings: [
                    .unsafeFlags(["-L", runtime + "/lib", "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
                    .linkedLibrary("onnxruntime")
                ]),
        .executableTarget(name: "ShiftLab", dependencies: [
            "ORTBridge", .product(name: "ShiftVision", package: "Shift")
        ])
    ],
    cxxLanguageStandard: .cxx17
)
