// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Evaluate",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../Packages/AnalysisEngine")],
    targets: [
        .executableTarget(
            name: "evaluate",
            dependencies: [.product(name: "AnalysisEngine", package: "AnalysisEngine")]
        ),
    ]
)
