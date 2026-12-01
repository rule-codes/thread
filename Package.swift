// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "threads",
    platforms: [
        .macOS(.v27),
        .iOS(.v27),
        .tvOS(.v27),
        .watchOS(.v27),
        .visionOS(.v27),
    ],
    products: [

        .library(name: "Thread Barrier", targets: ["Thread Barrier"]),
        .library(name: "Thread Gate", targets: ["Thread Gate"]),
        .library(name: "Thread Semaphore", targets: ["Thread Semaphore"]),
        .library(name: "Thread Worker", targets: ["Thread Worker"]),
        .library(name: "Thread Pool", targets: ["Thread Pool"]),
        .library(name: "Thread Actor", targets: ["Thread Actor"]),

        .library(name: "Threads", targets: ["Threads"]),
    ],
    dependencies: [
        .package(url: "https://github.com/rule-codes/kernel", branch: "main"),
        .package(url: "https://github.com/rule-codes/executors", branch: "main"),
        .package(url: "https://github.com/rule-codes/finite", branch: "main", traits: ["Tagged"]),
        .package(
            url: "https://github.com/rule-codes/synchronizers",
            branch: "main"
        ),
        .package(
            url: "https://github.com/rule-codes/async-semaphore",
            branch: "main"
        ),
        .package(
            url: "https://github.com/rule-codes/cardinal",
            branch: "main"
        ),
        .package(
            url: "https://github.com/rule-codes/either",
            branch: "main"
        ),
        .package(
            url: "https://github.com/rule-codes/ownership",
            branch: "main"
        ),
    ],
    targets: [

        .target(
            name: "Thread Barrier",
            dependencies: [
                .product(name: "Synchronizer Blocking", package: "synchronizers")
            ]
        ),
        .target(
            name: "Thread Gate",
            dependencies: [
                .product(name: "Synchronizer Blocking", package: "synchronizers")
            ]
        ),
        .target(
            name: "Thread Semaphore",
            dependencies: [
                .product(name: "Synchronizer Blocking", package: "synchronizers")
            ]
        ),
        .target(
            name: "Thread Worker",
            dependencies: [
                .product(name: "Synchronizer Blocking", package: "synchronizers")
            ]
        ),

        .target(
            name: "Thread Pool",
            dependencies: [
                .product(name: "Executors", package: "executors"),
                .product(name: "Async Semaphore", package: "async-semaphore"),
                .product(name: "Cardinal", package: "cardinal"),
                .product(name: "Either", package: "either"),
                .product(name: "Ownership", package: "ownership"),
                .product(name: "Synchronizer Blocking", package: "synchronizers"),
            ]
        ),
        .target(
            name: "Thread Actor",
            dependencies: [
                .product(name: "Executors", package: "executors")
            ]
        ),

        .target(
            name: "Threads",
            dependencies: [
                .target(name: "Thread Barrier"),
                .target(name: "Thread Gate"),
                .target(name: "Thread Semaphore"),
                .target(name: "Thread Worker"),
                .target(name: "Thread Pool"),
                .target(name: "Thread Actor"),
            ]
        ),

        .testTarget(
            name: "Thread Semaphore Tests",
            dependencies: [
                .target(name: "Thread Semaphore"),
                .target(name: "Thread Gate"),
                .product(name: "Kernel Test Support", package: "kernel"),
            ]
        ),
        .testTarget(
            name: "Thread Actor Tests",
            dependencies: [
                .target(name: "Thread Actor")
            ]
        ),
        .testTarget(
            name: "Thread Pool Tests",
            dependencies: [
                .target(name: "Thread Pool"),
                .target(name: "Thread Gate"),
                .product(name: "Async Semaphore", package: "async-semaphore"),
                .product(name: "Kernel Test Support", package: "kernel"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)

for target in package.targets where ![.system, .binary, .plugin, .macro].contains(target.type) {
    let ecosystem: [SwiftSetting] = [
        .strictMemorySafety(),
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("MemberImportVisibility"),
        .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
        .enableExperimentalFeature("Lifetimes"),
        .enableUpcomingFeature("InferIsolatedConformances"),
    ]

    let package: [SwiftSetting] = []

    target.swiftSettings = (target.swiftSettings ?? []) + ecosystem + package
}
