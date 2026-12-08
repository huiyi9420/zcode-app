// swift-tools-version:5.3

import PackageDescription

let package = Package(
    name: "DKCamera",
    platforms: [.iOS(.v8)],
    products: [
        .library(
            name: "DKCamera",
            targets: ["DKCamera"]
        )
    ],
    dependencies: [],
    // ZCode 补丁: 原文件此处有非法参数 version: "1.6.8" (Package init 不接受,
    // vendored path 依赖下 SwiftPM 编译 manifest 直接报 extra argument), 删除。
    targets: [
        .target(
            name: "DKCamera",
            dependencies: [],
            path: "DKCamera"
        )
    ]
)