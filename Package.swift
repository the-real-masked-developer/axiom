// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AxiomCore",
    platforms: [.iOS("26.0"), .watchOS("26.0"), .macOS(.v14)],
    products: [.library(name: "AxiomCore", targets: ["AxiomCore"])],
    targets: [
        .target(name: "AxiomCore", path: "packages/AxiomCore/Sources"),
        .testTarget(name: "AxiomCoreTests", dependencies: ["AxiomCore"], path: "packages/AxiomCore/Tests")
    ]
)
