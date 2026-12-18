// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OrbitClean",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "OrbitClean", targets: ["OrbitCleanApp"]),
        .executable(name: "OrbitSelfTest", targets: ["OrbitSelfTest"]),
        .library(name: "OrbitCore", targets: ["OrbitCore"])
    ],
    targets: [
        .target(name: "OrbitKit", resources: [.process("Resources")]),
        .target(name: "OrbitCore", dependencies: ["OrbitKit"], resources: [.process("Resources")], linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "OrbitUI", dependencies: ["OrbitKit", "OrbitCore"]),
        .executableTarget(name: "OrbitCleanApp", dependencies: ["OrbitUI", "OrbitCore", "OrbitKit"]),
        .executableTarget(name: "OrbitSelfTest", dependencies: ["OrbitCore", "OrbitKit", "OrbitUI"],
                          path: "Tests/OrbitCoreTests")
    ],
    swiftLanguageModes: [.v5]
)
