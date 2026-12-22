// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TuckBar",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "TuckBar", targets: ["TuckBar"])
    ],
    targets: [
        .executableTarget(
            name: "TuckBar",
            path: "Sources/TuckBar",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)