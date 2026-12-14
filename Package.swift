// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FontFetch",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "fontfetch", targets: ["fontfetch"]),
        .executable(name: "FontFetchApp", targets: ["FontFetchApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.20")
    ],
    targets: [
        .target(name: "FontCore", dependencies: ["ZIPFoundation"], resources: [.copy("catalog.tsv")]),
        .executableTarget(name: "fontfetch", dependencies: ["FontCore"]),
        .executableTarget(name: "FontFetchApp", dependencies: ["FontCore"]),
        .executableTarget(name: "FontCoreTests", dependencies: ["FontCore", "ZIPFoundation"], path: "Tests/FontCoreTests")
    ]
)
