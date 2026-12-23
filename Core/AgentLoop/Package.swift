// swift-tools-version: 6.0
import PackageDescription

// Modified for YQcontrol (2026): the game engines.

let package = Package(
    name: "AgentLoop",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "AgentLoop", targets: ["AgentLoop", "GameBrains"])],
    dependencies: [.package(path: "../StardiveProtocol")],
    targets: [
        // Stockfish 11 with a small C door. GPLv3: see Sources/CStockfish/COPYING.txt.
        .target(
            name: "CStockfish",
            exclude: ["COPYING.txt", "AUTHORS.txt"],
            cxxSettings: [.define("NDEBUG"), .define("IS_64BIT"), .define("USE_POPCNT")]
        ),
        // A small neural network that tells chess pieces apart.
        .target(name: "CPieceReader"),
        .target(name: "GameBrains", dependencies: ["CStockfish", "CPieceReader"]),
        .target(name: "AgentLoop", dependencies: ["StardiveProtocol", "GameBrains"]),
        .testTarget(name: "GameBrainsTests", dependencies: ["GameBrains"]),
        .testTarget(name: "AgentLoopTests", dependencies: ["AgentLoop", "StardiveProtocol"]),
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx14
)
