// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "novrin-store",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../novrin-kit")],
    targets: [
        // The catalog, downloads, and installing, updating and removing apps. No window.
        .target(name: "StoreCore", dependencies: [.product(name: "NovrinKit", package: "novrin-kit")]),
        // The window and the app around it.
        .target(name: "StoreApp", dependencies: ["StoreCore", .product(name: "NovrinKit", package: "novrin-kit"), .product(name: "NovrinUI", package: "novrin-kit")]),
        // Only starts the library above.
        .executableTarget(name: "NovrinStore", dependencies: ["StoreApp"]),
        .testTarget(name: "StoreCoreTests", dependencies: ["StoreCore"]),
        .testTarget(name: "StoreAppTests", dependencies: ["StoreApp", "StoreCore"]),
    ],
    swiftLanguageModes: [.v6]
)
