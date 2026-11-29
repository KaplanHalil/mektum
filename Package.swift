// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "GizliKasa",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "GizliKasa", targets: ["GizliKasa"]),
        .library(name: "GizliKasaCore", targets: ["GizliKasaCore"]),
    ],
    targets: [
        .target(name: "GizliKasaCore"),
        .executableTarget(name: "GizliKasa", dependencies: ["GizliKasaCore"]),
        // Command Line Tools ortamında XCTest/Swift Testing makroları olmadığı için
        // testler bağımsız bir program olarak çalışır:  swift run GizliKasaSelfTest
        .executableTarget(name: "GizliKasaSelfTest", dependencies: ["GizliKasaCore"]),
    ]
)
