// swift-tools-version: 6.0
import PackageDescription

#if os(macOS)
let packagePlatforms: [SupportedPlatform]? = [.macOS(.v14)]
#else
let packagePlatforms: [SupportedPlatform]? = nil
#endif

var products: [Product] = [
    .library(name: "MacUIKit", targets: ["MacUIKit"]),
    .executable(name: "macui", targets: ["macui"]),
]
var targets: [Target] = [
    .target(name: "MacUIKit"),
    .executableTarget(name: "macui", dependencies: ["MacUIKit"]),
    .testTarget(name: "MacUIKitTests", dependencies: ["MacUIKit"]),
]
#if os(macOS)
products.append(.executable(name: "MacUIDemo", targets: ["MacUIDemo"]))
targets.append(
    .executableTarget(
        name: "MacUIDemo",
        path: "Demo/MacUIDemo"
    )
)
#endif

let package = Package(
    name: "macui",
    platforms: packagePlatforms,
    products: products,
    targets: targets
)
