// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Hushbox",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Hushbox", targets: ["Hushbox"]),
        .library(name: "HushboxCore", targets: ["HushboxCore"]),
    ],
    targets: [
        .target(name: "HushboxCore"),
        .executableTarget(name: "Hushbox", dependencies: ["HushboxCore"]),
        // Command Line Tools ortamında XCTest/Swift Testing makroları olmadığı için
        // testler bağımsız bir program olarak çalışır:  swift run HushboxSelfTest
        .executableTarget(name: "HushboxSelfTest", dependencies: ["HushboxCore"]),
    ]
)
