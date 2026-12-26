// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Link the exact archive built by Cargo, never a developer's system dylib.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let archive = root.appendingPathComponent("target/release/libpreviewon_ffi.a")
let rust: [LinkerSetting] = [.unsafeFlags(["-Xlinker", archive.path])]

let package = Package(
    name: "PreviewOn",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "PreviewOn", targets: ["PreviewOn"])],
    targets: [
        .systemLibrary(name: "CPreviewOn", path: "bindings/c/include"),
        .target(
            name: "PreviewOnKernel", dependencies: ["CPreviewOn"], path: "bindings/swift",
            linkerSettings: rust),
        .target(name: "MacWorkspace", dependencies: ["PreviewOnKernel"], path: "apps/macos/Sources"),
        .executableTarget(name: "PreviewOn", dependencies: ["MacWorkspace"], path: "apps/macos/Entry"),
        .testTarget(
            name: "MacWorkspaceTests", dependencies: ["MacWorkspace", "PreviewOnKernel"],
            path: "apps/macos/Tests"),
    ]
)
