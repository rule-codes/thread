// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "thread",
    platforms: [
        .macOS(.v27),
        .iOS(.v27),
        .tvOS(.v27),
        .watchOS(.v27),
        .visionOS(.v27),
    ],
    products: [
        .library(name: "Thread", targets: ["Thread"])
    ],
    dependencies: [
        .package(url: "https://github.com/rule-codes/kernel", branch: "main"),
        .package(url: "https://github.com/rule-codes/executor", branch: "main"),
        .package(url: "https://github.com/rule-codes/tagged", branch: "main"),
        .package(url: "https://github.com/rule-codes/clock", branch: "main"),
        .package(url: "https://github.com/rule-codes/property", branch: "main"),
        .package(url: "https://github.com/rule-codes/ordinal", branch: "main"),
        .package(url: "https://github.com/rule-codes/index", branch: "main"),
        .package(url: "https://github.com/rule-codes/queue", branch: "main"),
        .package(url: "https://github.com/rule-codes/cpu", branch: "main"),
        .package(
            url: "https://github.com/rule-codes/synchronizer",
            branch: "main"
        ),
        .package(
            url: "https://github.com/rule-codes/async",
            branch: "main",
            traits: ["Semaphore"]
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
            name: "Thread",
            dependencies: [
                .product(name: "Async Semaphore", package: "async"),
                .product(name: "Cardinal", package: "cardinal"),
                .product(name: "Clock Concurrency", package: "clock"),
                .product(name: "CPU", package: "cpu"),
                .product(name: "Either", package: "either"),
                .product(name: "Executor", package: "executor"),
                .product(name: "Index", package: "index"),
                .product(name: "Kernel", package: "kernel"),
                .product(name: "Ordinal", package: "ordinal"),
                .product(name: "Ownership", package: "ownership"),
                .product(name: "Property", package: "property"),
                .product(name: "Queue", package: "queue"),
                .product(name: "Synchronizer", package: "synchronizer"),
                .product(name: "Tagged", package: "tagged"),
            ]
        ),
        .testTarget(
            name: "Thread Tests",
            dependencies: [
                .target(name: "Thread"),
                .product(name: "Async Semaphore", package: "async"),
                .product(name: "Clock Concurrency", package: "clock"),
                .product(name: "Either", package: "either"),
                .product(name: "Kernel", package: "kernel"),
                .product(name: "Kernel Test Support", package: "kernel"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)

for target in package.targets where ![.system, .binary, .plugin, .macro].contains(target.type) {
    target.swiftSettings =
        (target.swiftSettings ?? []) + [
            .strictMemorySafety(),
            .enableUpcomingFeature("ExistentialAny"),
            .enableUpcomingFeature("InternalImportsByDefault"),
            .enableUpcomingFeature("MemberImportVisibility"),
            .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            .enableUpcomingFeature("InferIsolatedConformances"),
            .enableExperimentalFeature("Lifetimes"),
            .treatAllWarnings(as: .error),
        ]
}
