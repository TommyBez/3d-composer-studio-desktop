// swift-tools-version: 6.2

import Foundation
import PackageDescription

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let package = Package(
    name: "Orbita", platforms: [.macOS(.v15)],
    products: [.executable(name: "Orbita", targets: ["Orbita"])],
    targets: [
        .target(
            name: "CStudio", exclude: ["world/LICENSE.txt"],
            publicHeadersPath: "include", cxxSettings: [.headerSearchPath("world")],
            linkerSettings: [
                .unsafeFlags(["-L", root.appendingPathComponent("Engine/target/release").path]),
                .linkedLibrary("orbita_audio"),
            ]),
        .target(name: "Music", dependencies: ["CStudio"]),
        .target(name: "StageKit", dependencies: ["Music"]),
        .executableTarget(name: "StageLab", dependencies: ["StageKit", "Music"]),
        .executableTarget(name: "Orbita", dependencies: ["Music", "CStudio", "StageKit"]),
        .executableTarget(name: "StudioLab", dependencies: ["Music", "CStudio"]),
        .testTarget(name: "MusicTests", dependencies: ["Music", "CStudio"]),
    ],
    cxxLanguageStandard: .cxx17
)
