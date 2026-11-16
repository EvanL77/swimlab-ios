// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "AnalysisEngine",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "AnalysisEngine", targets: ["AnalysisEngine"]),
    ],
    targets: [
        .target(name: "AnalysisEngine"),
        .testTarget(
            name: "AnalysisEngineTests",
            dependencies: ["AnalysisEngine"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
