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

        .library(name: "Thread Barrier", targets: ["Thread Barrier"]),
        .library(name: "Thread Gate", targets: ["Thread Gate"]),
        .library(name: "Thread Semaphore", targets: ["Thread Semaphore"]),
        .library(name: "Thread Worker", targets: ["Thread Worker"]),
        .library(name: "Thread Pool", targets: ["Thread Pool"]),
        .library(name: "Thread Actor", targets: ["Thread Actor"]),
        .library(name: "Thread Executor", targets: ["Thread Executor"]),

        .library(name: "Threads", targets: ["Threads"]),
    ],
    dependencies: [
        .package(url: "https://github.com/rule-codes/kernel", branch: "main"),
        .package(url: "https://github.com/rule-codes/executor", branch: "main"),
        .package(url: "https://github.com/rule-codes/tagged", branch: "main"),
        .package(url: "https://github.com/rule-codes/clock", branch: "main"),
        .package(url: "https://github.com/rule-codes/property", branch: "main"),
        .package(url: "https://github.com/rule-codes/ordinal", branch: "main"),
        .package(url: "https://github.com/rule-codes/index", branch: "main"),
        .package(url: "https://github.com/rule-codes/cpu", branch: "main"),
        .package(
            url: "https://github.com/rule-codes/synchronizer",
            branch: "main"
        ),
        .package(
            url: "https://github.com/rule-codes/async",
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
                .product(name: "Synchronizer Blocking", package: "synchronizer")
            ]
        ),
        .target(
            name: "Thread Gate",
            dependencies: [
                .product(name: "Synchronizer Blocking", package: "synchronizer")
            ]
        ),
        .target(
            name: "Thread Semaphore",
            dependencies: [
                .product(name: "Synchronizer Blocking", package: "synchronizer")
            ]
        ),
        .target(
            name: "Thread Worker",
            dependencies: [
                .product(name: "Synchronizer Blocking", package: "synchronizer")
            ]
        ),

        .target(
            name: "Thread Pool",
            dependencies: [
                .target(name: "Thread Executor"),
                .product(name: "Async Semaphore", package: "async"),
                .product(name: "Cardinal", package: "cardinal"),
                .product(name: "Either", package: "either"),
                .product(name: "Ownership", package: "ownership"),
                .product(name: "Synchronizer Blocking", package: "synchronizer"),
                .product(name: "Clock Concurrency", package: "clock"),
            ]
        ),
        .target(
            name: "Thread Actor",
            dependencies: [
                .target(name: "Thread Executor")
            ]
        ),

        .target(
            name: "Thread Executor",
            dependencies: [
                .product(name: "Tagged", package: "tagged"),
                .product(name: "Kernel", package: "kernel"),
                .product(name: "Clock Concurrency", package: "clock"),
                .product(name: "Synchronizer Blocking", package: "synchronizer"),
                .product(name: "Executor", package: "executor"),
                .product(name: "Property", package: "property"),
                .product(name: "Ordinal", package: "ordinal"),
                .product(name: "Index", package: "index"),
                .product(name: "CPU", package: "cpu"),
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
                .target(name: "Thread Executor"),
            ]
        ),
        .testTarget(
            name: "Thread Executor Tests",
            dependencies: [
                .target(name: "Thread Executor"),
                .product(name: "Kernel Test Support", package: "kernel"),
                .product(name: "Clock Concurrency", package: "clock"),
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
                .product(name: "Async Semaphore", package: "async"),
                .product(name: "Clock Concurrency", package: "clock"),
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
