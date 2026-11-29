// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Duo",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Duo",
            path: "Sources/Duo",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
