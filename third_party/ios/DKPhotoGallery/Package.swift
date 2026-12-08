// swift-tools-version:5.3
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "DKPhotoGallery",
    defaultLocalization: "en",
    products: [
        .library(
            name: "DKPhotoGallery",
            targets: ["DKPhotoGallery"]),
    ],
    dependencies: [
        // ZCode 补丁: 远程依赖改为 third_party/ios/ 内平级的 vendored 副本
        // (SwiftyGif master / SDWebImage 5.20.0), 消除构建期对 github.com 的访问。
        .package(path: "../SwiftyGif"),
        .package(path: "../SDWebImage"),
    ],
    targets: [
        .target(
            name: "DKPhotoGallery",
            dependencies: ["SwiftyGif", "SDWebImage"],
            path: "DKPhotoGallery"),
    ]
)
