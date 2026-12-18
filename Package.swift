// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LaunchPad",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "LaunchPad", targets: ["LaunchPadApp"]),
        .executable(name: "CoreCheck", targets: ["CoreCheck"]),
        .library(name: "LaunchPadCore", targets: ["LaunchPadCore"]),
    ],
    targets: [
        // Lógica pura (sem UI), testável.
        .target(
            name: "LaunchPadCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        // Aplicativo (AppKit/SwiftUI). O binário final se chama "LaunchPad".
        .executableTarget(
            name: "LaunchPadApp",
            dependencies: ["LaunchPadCore"]
        ),
        // Verificações com asserts, para o caso de `swift test` não rodar só com as Command Line Tools.
        .executableTarget(
            name: "CoreCheck",
            dependencies: ["LaunchPadCore"]
        ),
        .testTarget(
            name: "LaunchPadCoreTests",
            dependencies: ["LaunchPadCore"],
            swiftSettings: [
                // Só com as Command Line Tools, o plugin de macros do Swift Testing não está no caminho padrão.
                .unsafeFlags(["-plugin-path", "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"]),
            ]
        ),
    ]
)
