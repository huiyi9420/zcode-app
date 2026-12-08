// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "file_picker",
    platforms: [
        .iOS("12.0")
    ],
    products: [
        .library(name: "file-picker", targets: ["file_picker"])
    ],
    dependencies: [
        // ZCode 补丁: 原版走 github.com 远程依赖, 构建环境无法直连 GitHub (SPM resolve
        // 报 Empty reply from server)。改为 third_party/ios/ 下的本地 vendored 副本
        // (DKImagePickerController branch 4.3.9), 其传递依赖也已全部本地化, 见
        // third_party/ios/DKImagePickerController/Package.swift。
        //
        // 注意相对路径层级: Flutter 把本包 symlink 到
        // ios/Flutter/ephemeral/Packages/.packages/file_picker, 而 Xcode 的 SPM
        // 以 symlink 逻辑位置 (而非 realpath) 为基准解析 path 依赖, 因此这里向上
        // 6 级到项目根再进 third_party/ios/。
        .package(name: "DKImagePickerController", path: "../../../../../../third_party/ios/DKImagePickerController")
    ],
    targets: [
        .target(
            name: "file_picker",
            dependencies: [
                .product(name: "DKImagePickerController", package: "DKImagePickerController")
            ],
            resources: [
                .process("PrivacyInfo.xcprivacy")
            ],
            cSettings: [
                .headerSearchPath("include/file_picker"),
                .define("PICKER_MEDIA"),
                .define("PICKER_AUDIO"),
                .define("PICKER_DOCUMENT")
            ]
        )
    ]
)
