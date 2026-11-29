// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Mektum",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Mektum", targets: ["Mektum"]),
        .library(name: "MektumCore", targets: ["MektumCore"]),
    ],
    targets: [
        .target(name: "MektumCore"),
        .executableTarget(name: "Mektum", dependencies: ["MektumCore"]),
        // Command Line Tools ortamında XCTest/Swift Testing makroları olmadığı için
        // testler bağımsız bir program olarak çalışır:  swift run MektumSelfTest
        .executableTarget(name: "MektumSelfTest", dependencies: ["MektumCore"]),
    ]
)
