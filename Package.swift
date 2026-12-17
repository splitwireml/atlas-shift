// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Bundle builds stage the verified ONNX artifacts first. A checkout without
// the models can still run the original Vision CLI, tests and menu app.
let updates = ProcessInfo.processInfo.environment["SHIFT_UPDATES"] == "1"
let sparkle = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("build/sparkle").path
let snapshots = ProcessInfo.processInfo.environment["SHIFT_SNAPSHOTS"] == "1"
let profiling = snapshots && ProcessInfo.processInfo.environment["SHIFT_PROFILE"] == "1"
let runtime = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("build/lab-assets/onnxruntime-osx-arm64-1.23.2").path

let package = Package(
    name: "Shift",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "ShiftCore", targets: ["ShiftCore"]),
        .library(name: "ShiftVision", targets: ["ShiftVision"]),
        .executable(name: "Shift", targets: ["ShiftApp"]),
        .executable(name: "shift-spike", targets: ["ShiftSpikeCLI"])
    ],
    targets: [
        .target(
            name: "ShiftCore",
            dependencies: [],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "ShiftVision",
            dependencies: snapshots ? ["ShiftCore", "ShiftPose"] : ["ShiftCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ] + (snapshots ? [.define("SHIFT_SNAPSHOTS")] : [])
        ),
        .executableTarget(
            name: "ShiftSpikeCLI",
            dependencies: ["ShiftCore", "ShiftVision"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "ShiftApp",
            dependencies: ["ShiftCore", "ShiftVision"],
            swiftSettings: [.swiftLanguageMode(.v6)] + (profiling ? [.define("SHIFT_PROFILE")] : [])
                + (updates ? [.define("SHIFT_UPDATES"), .unsafeFlags(["-F", sparkle])] : []),
            linkerSettings: updates ? [
                .unsafeFlags(["-F", sparkle] + (snapshots ? [] : [
                    "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"
                ])),
                .linkedFramework("Sparkle")
            ] : []
        ),
        .testTarget(
            name: "ShiftCoreTests",
            dependencies: ["ShiftCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "ShiftVisionTests",
            dependencies: ["ShiftCore", "ShiftVision"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ],
    cxxLanguageStandard: .cxx17
)

if snapshots {
    package.targets += [
        .target(name: "ORTBridge", path: "Lab/Sources/ORTBridge",
                cxxSettings: [.unsafeFlags(["-I", runtime + "/include"])],
                linkerSettings: [
                    .unsafeFlags(["-L", runtime + "/lib", "-Xlinker", "-rpath",
                                  "-Xlinker", "@executable_path/../Frameworks"]),
                    .linkedLibrary("onnxruntime")
                ]),
        .target(name: "ShiftPose", dependencies: ["ShiftCore", "ORTBridge"],
                path: "Lab/Sources/ShiftLab/Inference", swiftSettings: [.define("SHIFT_SNAPSHOTS")])
    ]
}
