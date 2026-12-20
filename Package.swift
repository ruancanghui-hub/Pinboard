// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Pinboard", platforms: [.macOS(.v14)],
    products: [.executable(name: "Pinboard", targets: ["Pinboard"])],
    targets: [.executableTarget(name: "Pinboard"),
              .testTarget(name: "PinboardTests", dependencies: ["Pinboard"])])
