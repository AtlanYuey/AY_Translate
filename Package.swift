// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "ScreenTranslationCore",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [.library(name: "ScreenTranslationCore", targets: ["ScreenTranslationCore"])],
    targets: [
        .target(name: "ScreenTranslationCore", path: "ScreenTranslate/Core", resources: [.copy("TextReader")], swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "ScreenTranslationCoreTests", dependencies: ["ScreenTranslationCore"], resources: [.copy("Fixtures")])
    ],
    swiftLanguageModes: [.v6]
)
