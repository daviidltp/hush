// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "Boveda",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        // Lógica compartida con la app de iPhone (iOS/).
        .library(name: "BovedaCore", targets: ["BovedaCore"]),
        .executable(name: "Boveda", targets: ["Boveda"]),
        .executable(name: "HushBridge", targets: ["HushBridge"]),
        .executable(name: "HushMenu", targets: ["HushMenu"]),
        .executable(name: "HushAgent", targets: ["HushAgent"]),
    ],
    dependencies: [
        // Copia local de KDBXKit (commit e9b8839) con un parche en las fechas; ver Vendor/KDBXKit/PARCHE-BOVEDA.md.
        .package(path: "Vendor/KDBXKit"),
        // Actualizaciones automáticas firmadas (EdDSA) desde las versiones de GitHub. 2.9 o más: comprueba el appcast firmado.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.0"),
    ],
    targets: [
        .target(
            name: "BovedaCore",
            dependencies: [.product(name: "KDBXKit", package: "KDBXKit")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Boveda",
            dependencies: ["BovedaCore", .product(name: "KDBXKit", package: "KDBXKit"), .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Puente de mensajería nativa para la extensión del navegador (va dentro de la app como «hush-bridge»).
        .executableTarget(
            name: "HushBridge",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Servidor MCP para los agentes (Claude Code, Codex…); va dentro de la app como «hush-agent».
        .executableTarget(
            name: "HushAgent",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Ayudante que pone el icono en la barra de menús (va dentro de la app como Helpers/HushMenu.app).
        .executableTarget(
            name: "HushMenu",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "BovedaCoreTests",
            dependencies: ["BovedaCore", .product(name: "KDBXKit", package: "KDBXKit")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
