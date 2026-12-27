// swift-tools-version:5.9
import PackageDescription
import Foundation

// The Linux transport (OpenSSL) and the Apple transport (Network.framework) both sit behind
// SwavoCore's TlsProvider protocol. On Apple machines the OpenSSL C shim compiles to an empty
// module (its code is guarded by __linux__), so Apple apps only ever use Network.framework.
// On Linux, set SWAVO_OPENSSL_INCLUDE/SWAVO_OPENSSL_LIB or place headers in .openssl-include.
let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let fm = FileManager.default
var cSettings: [CSetting] = []
var swiftSettings: [SwiftSetting] = []
// headerSearchPath is relative to the target directory (Sources/CSwavoOpenSSL).
// On CI runners (and any machine with libssl-dev) the system /usr/include/openssl is used;
// locally without root, unpack libssl-dev headers there. The directory is gitignored.
if fm.fileExists(atPath: packageDir + "/Sources/CSwavoOpenSSL/.openssl-include/openssl/ssl.h") {
    cSettings.append(.headerSearchPath(".openssl-include"))
}

// The SwiftUI app layer (SwavoUI) and the macOS app (SwavoMac) only exist on macOS: SwiftUI
// and AppKit are Apple SDKs. On Linux the package builds just the core, the OpenSSL
// transport and swavo-node, which is what the interop suite drives.
var extraTargets: [Target] = []
var products: [Product] = [
    .library(name: "SwavoCore", targets: ["SwavoCore"]),
    .executable(name: "swavo-node", targets: ["swavo-node"]),
]
#if os(macOS)
// SwavoUI is also the shared SwiftUI layer of the iOS app (built through SwavoIOS.xcodeproj),
// so it is exported as its own library product.
products.append(.library(name: "SwavoUI", targets: ["SwavoUI"]))
extraTargets = [
    .target(
        name: "SwavoUI",
        dependencies: ["SwavoCore"],
        path: "Sources/SwavoUI",
        resources: [.process("Resources")]
    ),
    .executableTarget(
        name: "SwavoMac",
        dependencies: ["SwavoCore", "SwavoUI"],
        path: "Sources/SwavoMac"
    ),
]
#endif

let package = Package(
    name: "SwavoApple",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: products,
    dependencies: [
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0"),
    ],
    targets: [
        .target(
            name: "CSwavoOpenSSL",
            path: "Sources/CSwavoOpenSSL",
            publicHeadersPath: "include",
            cSettings: cSettings
        ),
        .target(
            name: "SwavoCore",
            dependencies: [
                .product(name: "Crypto", package: "swift-crypto"),
                "CSwavoOpenSSL",
            ],
            swiftSettings: swiftSettings,
            linkerSettings: [
                .linkedLibrary("ssl", .when(platforms: [.linux])),
                .linkedLibrary("crypto", .when(platforms: [.linux])),
            ]
        ),
        .executableTarget(name: "swavo-node", dependencies: ["SwavoCore"]),
        .testTarget(name: "SwavoCoreTests", dependencies: ["SwavoCore"]),
    ] + extraTargets,
    swiftLanguageVersions: [.v5]
)
