// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PlanAnalysis",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PlanAnalysisCore", targets: ["PlanAnalysisCore"]),
        .executable(name: "PlanAnalysisApp", targets: ["PlanAnalysisApp"]),
        .executable(name: "plananalysis", targets: ["PlanAnalysisCLI"]),
    ],
    targets: [
        .target(name: "PlanAnalysisCore"),
        .executableTarget(
            name: "PlanAnalysisApp",
            dependencies: ["PlanAnalysisCore"]
        ),
        .executableTarget(
            name: "PlanAnalysisCLI",
            dependencies: ["PlanAnalysisCore"]
        ),
        .testTarget(
            name: "PlanAnalysisCoreTests",
            dependencies: ["PlanAnalysisCore"]
        ),
    ]
)
