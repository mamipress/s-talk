// swift-tools-version:5.10
import PackageDescription

// Large main-thread stack for deep Smalltalk recursion (the interpreter is recursive).
let bigStack: [LinkerSetting] = [.unsafeFlags(["-Xlinker", "-stack_size", "-Xlinker", "0x20000000"])]

let package = Package(
    name: "s-talk",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "STalkCore", targets: ["STalkCore"]),
        .library(name: "STalkPackages", targets: ["STalkPackages"]),
        .library(name: "STalkKit", targets: ["STalkKit"]),
        .library(name: "STalkUI", targets: ["STalkUI"]),
        .library(name: "STalkBuilder", targets: ["STalkBuilder"]),
        .library(name: "STalkPackagesUI", targets: ["STalkPackagesUI"]),
        .library(name: "STalkSwiftUIX", targets: ["STalkSwiftUIX"]),
        .executable(name: "STalkApp", targets: ["STalkApp"]),
        .executable(name: "STalkRunner", targets: ["STalkRunner"]),
        .executable(name: "EmbedDemo", targets: ["EmbedDemo"]),
        .executable(name: "stalk", targets: ["stalk"]),
        .executable(name: "stalk-test", targets: ["stalk-test"]),
    ],
    dependencies: [
        .package(url: "https://github.com/SwiftUIX/SwiftUIX.git", from: "0.3.0"),
    ],
    targets: [
        .target(
            name: "STShim",
            cSettings: [.unsafeFlags(["-fno-objc-arc"])],
            linkerSettings: [.linkedLibrary("ffi"), .linkedFramework("Foundation")]
        ),
        .target(name: "STalkCore", dependencies: ["STShim"]),
        // Packages: resolution, fetching (git, zip, path), stalk pkg. Loading packages is in STalkCore (the runner does not link this).
        .target(name: "STalkPackages", dependencies: ["STalkCore"]),
        .executableTarget(name: "stalk", dependencies: ["STalkCore", "STalkPackages"], linkerSettings: bigStack),
        .executableTarget(name: "stalk-test", dependencies: ["STalkCore", "STalkPackages"], linkerSettings: bigStack),
        // AppKit tools (workspace, inspector, class browser, embedding API). STalkCore stays AppKit-free.
        .target(name: "STalkKit", dependencies: ["STalkCore", "STShim"], linkerSettings: [.linkedFramework("AppKit")]),
        // Stage 4: .stui model + registry + runtime loader (no builder), the builder editor, and the SwiftUIX adapters.
        .target(name: "STalkUI", dependencies: ["STalkKit", "STalkCore"], linkerSettings: [.linkedFramework("AppKit")]),
        .target(name: "STalkBuilder", dependencies: ["STalkUI", "STalkKit", "STalkCore"]),
        // Stage 7: the Packages window of the IDE (fetching code stays out of the distribution runner).
        .target(name: "STalkPackagesUI", dependencies: ["STalkKit", "STalkPackages", "STalkCore"]),
        .target(name: "STalkSwiftUIX", dependencies: ["STalkUI", .product(name: "SwiftUIX", package: "SwiftUIX")]),
        .executableTarget(name: "STalkApp", dependencies: ["STalkKit", "STalkUI", "STalkBuilder", "STalkSwiftUIX", "STalkPackages", "STalkPackagesUI"], linkerSettings: bigStack),
        // Runtime of applications made with s-talk (Packaging/make-app.sh): no IDE main menu, no UI builder.
        .executableTarget(name: "STalkRunner", dependencies: ["STalkKit", "STalkUI", "STalkSwiftUIX"], linkerSettings: bigStack),
        .executableTarget(name: "EmbedDemo", dependencies: ["STalkKit"], path: "Examples/23_EmbedDemo", linkerSettings: bigStack),
    ],
    swiftLanguageVersions: [.v5]
)
