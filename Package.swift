// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BlitzSDK",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "BlitzSDK", targets: ["BlitzSDK"]),
    ],
    targets: [
        .target(
            name: "BlitzSDK",
            resources: [.copy("PrivacyInfo.xcprivacy")]
        ),
        .testTarget(name: "BlitzSDKTests", dependencies: ["BlitzSDK"]),
    ]
)
