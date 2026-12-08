// swift-tools-version:5.3
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "DKImagePickerController",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v9),
    ],
    products: [
        .library(
            name: "DKImagePickerController",
            targets: ["DKImagePickerController"]),
    ],
    dependencies: [
        // ZCode 补丁: 三个远程依赖全部改为 third_party/ios/ 内平级的 vendored 副本,
        // 消除构建期对 github.com 的访问 (DKCamera master / DKPhotoGallery master /
        // TOCropViewController 2.7.4)。
        .package(path: "../DKCamera"),
        .package(path: "../DKPhotoGallery"),
        .package(path: "../TOCropViewController"),
    ],
    targets: [
        .target(
            name: "DKImagePickerController",
            dependencies: ["DKCamera", "DKPhotoGallery", "TOCropViewController"],
            path: "Sources"),
    ]
)
