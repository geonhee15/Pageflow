// swift-tools-version: 6.0
import PackageDescription

let modern: [SwiftSetting] = [.enableUpcomingFeature("BareSlashRegexLiterals")]

let package = Package(
    name: "Pageflow",
    platforms: [.macOS(.v15)],
    targets: [
        // 문서 변환, 사전, 마블링 등 화면과 무관한 부분
        .target(name: "PageflowCore", swiftSettings: modern),
        // 앱 본체
        .executableTarget(name: "Pageflow", dependencies: ["PageflowCore"], swiftSettings: modern),
        // 앱 아이콘을 그리는 도구
        .executableTarget(name: "IconForge", dependencies: ["PageflowCore"], swiftSettings: modern),
        .testTarget(name: "PageflowCoreTests", dependencies: ["PageflowCore"], swiftSettings: modern),
    ],
    swiftLanguageModes: [.v5]
)
