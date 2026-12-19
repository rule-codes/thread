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
        .library(name: "Thread", targets: ["Thread"]),
        .library(name: "Thread Event", targets: ["Thread Event"]),
        .library(name: "Thread Event Stream", targets: ["Thread Event Stream"]),
        .library(name: "Thread Completion", targets: ["Thread Completion"]),
        .library(name: "Thread Lease", targets: ["Thread Lease"]),
        .library(name: "Thread Factory", targets: ["Thread Factory"]),
    ],
    traits: [
        .trait(name: "Lease", description: "Thread Lease: POSIX.Kernel.Lease, a region of bytes that goes back where it came from, over Pool and Memory"),
        .trait(
            name: "Event",
            description: "Thread Event: POSIX.Kernel.Event.Actor, the actor of the event loop Thread.Executor.Polling (kqueue, epoll), over IO and Async Channel",
            enabledTraits: ["Lease"]
        ),
        .trait(
            name: "Completion",
            description: "Thread Completion: POSIX.Kernel.Completion.Actor, the actor of the completion loop Thread.Executor.Completion (io_uring), over IO, Buffer and Dictionary",
            enabledTraits: ["Lease"]
        ),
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
        .package(url: "https://github.com/rule-codes/deque", branch: "main", traits: ["Stealing"]),
        .package(url: "https://github.com/rule-codes/cpu", branch: "main"),
        .package(url: "https://github.com/rule-codes/stack", branch: "main", traits: ["Atomic"]),
        .package(
            url: "https://github.com/rule-codes/synchronizer",
            branch: "main"
        ),
        .package(
            url: "https://github.com/rule-codes/async",
            branch: "main",
            traits: ["Deque", "Semaphore"]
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
        .package(url: "https://github.com/rule-codes/io", branch: "main"),
        .package(url: "https://github.com/rule-codes/buffer", branch: "main", traits: ["Linear"]),
        .package(url: "https://github.com/rule-codes/memory", branch: "main"),
        .package(url: "https://github.com/rule-codes/pool", branch: "main", traits: ["Concurrency"]),
        .package(url: "https://github.com/rule-codes/dictionary", branch: "main"),
        .package(url: "https://github.com/rule-codes/hash-table", branch: "main"),
        .package(
            url: "https://github.com/rule-codes/storage",
            branch: "main",
            traits: ["Generational", "Memory"]
        ),
        .package(url: "https://github.com/rule-codes/linux-kernel", branch: "main"),
        .package(url: "https://github.com/rule-codes/apple-darwin", branch: "main"),
        .package(url: "https://github.com/rule-codes/span", branch: "main", traits: ["Byte"]),
        .package(url: "https://github.com/rule-codes/byte", branch: "main"),
        .package(url: "https://github.com/rule-codes/stream", branch: "main"),
        .package(url: "https://github.com/rule-codes/benchmark", branch: "main", traits: ["Clock"]),
    ],
    targets: [
        .target(
            name: "Thread",
            dependencies: [
                .product(name: "Async Semaphore", package: "async"),
                .product(name: "Cardinal", package: "cardinal"),
                .product(name: "Clock Concurrency", package: "clock"),
                .product(name: "CPU", package: "cpu"),
                .product(name: "Deque", package: "deque"),
                .product(name: "Deque Stealing", package: "deque"),
                .product(name: "Either", package: "either"),
                .product(name: "Executor", package: "executor"),
                .product(name: "Index", package: "index"),
                .product(name: "Kernel Completion", package: "kernel"),
                .product(name: "Kernel Event", package: "kernel"),
                .product(name: "Kernel Thread", package: "kernel"),
                .product(name: "Ordinal", package: "ordinal"),
                .product(name: "Ownership", package: "ownership"),
                .product(name: "Property", package: "property"),
                .product(name: "Queue", package: "queue"),
                .product(name: "Stack Atomic", package: "stack"),
                .product(name: "Synchronizer", package: "synchronizer"),
                .product(name: "Tagged", package: "tagged"),
            ]
        ),
        .target(
            name: "Thread Factory",
            dependencies: [
                .target(name: "Thread")
            ]
        ),
        .executableTarget(
            name: "Thread Factory Fixture",
            dependencies: [
                .target(name: "Thread"),
                .target(name: "Thread Factory"),
                .product(name: "Kernel Thread", package: "kernel"),
            ]
        ),
        .target(
            name: "Thread Lease",
            dependencies: [
                .product(name: "Kernel", package: "kernel"),
                .product(name: "Kernel Completion", package: "kernel"),
                .product(name: "Memory", package: "memory"),
                .product(name: "Pool", package: "pool"),
                .product(name: "Pool Bounded", package: "pool"),
            ]
        ),
        .target(
            name: "Thread Event",
            dependencies: [
                .target(name: "Thread"),
                .target(name: "Thread Lease"),
                .product(name: "Kernel", package: "kernel"),
                .product(name: "Kernel Event", package: "kernel"),
                .product(name: "IO", package: "io"),
                .product(name: "Async Lifecycle", package: "async"),
                .product(name: "Async Channel", package: "async"),
                .product(name: "Memory", package: "memory"),
                .product(name: "Ownership", package: "ownership"),
                .product(name: "Either", package: "either"),
                .product(
                    name: "Linux Kernel",
                    package: "linux-kernel",
                    condition: .when(platforms: [.linux])
                ),
                .product(
                    name: "Apple Darwin Kernel Event",
                    package: "apple-darwin",
                    condition: .when(platforms: [.macOS, .iOS, .tvOS, .watchOS, .visionOS])
                ),
            ]
        ),
        .target(
            name: "Thread Event Stream",
            dependencies: [
                .target(name: "Thread Event"),
                .product(name: "Byte", package: "byte"),
                .product(name: "Cardinal", package: "cardinal"),
                .product(name: "Kernel", package: "kernel"),
                .product(name: "Kernel Event", package: "kernel"),
                .product(name: "Stream", package: "stream"),
            ]
        ),
        .testTarget(
            name: "Thread Event Stream Tests",
            dependencies: [
                .target(name: "Thread Event"),
                .target(name: "Thread Event Stream"),
                .product(name: "Byte", package: "byte"),
                .product(name: "Clock Concurrency", package: "clock"),
                .product(name: "Kernel", package: "kernel"),
                .product(name: "Kernel Event", package: "kernel"),
                .product(name: "Stream", package: "stream"),
                .product(name: "Stream Test Support", package: "stream"),
            ]
        ),
        .target(
            name: "Thread Completion",
            dependencies: [
                .target(name: "Thread"),
                .target(name: "Thread Lease"),
                .product(name: "Kernel", package: "kernel"),
                .product(name: "Kernel Completion", package: "kernel"),
                .product(name: "IO", package: "io"),
                .product(name: "Buffer", package: "buffer"),
                .product(name: "Buffer Linear", package: "buffer"),
                .product(name: "Memory", package: "memory"),
                .product(name: "Dictionary", package: "dictionary"),
                .product(name: "Hash Table Indexed", package: "hash-table"),
                .product(name: "Storage", package: "storage"),
                .product(
                    name: "Linux Kernel",
                    package: "linux-kernel",
                    condition: .when(platforms: [.linux])
                ),
            ]
        ),
        .testTarget(
            name: "Thread Event Tests",
            dependencies: [
                .target(name: "Thread"),
                .target(name: "Thread Event"),
                .target(name: "Thread Completion"),
                .product(name: "Kernel", package: "kernel"),
                .product(name: "Kernel Completion", package: "kernel"),
                .product(name: "Kernel Event", package: "kernel"),
                .product(name: "Kernel Thread", package: "kernel"),
                .product(name: "IO Test Support", package: "io"),
                .product(name: "Async Channel", package: "async"),
                .product(name: "Synchronizer", package: "synchronizer"),
                .product(name: "Buffer", package: "buffer"),
                .product(name: "Buffer Test Support", package: "buffer"),
                .product(name: "Memory", package: "memory"),
                .product(name: "Memory Test Support", package: "memory"),
                .product(name: "Ownership", package: "ownership"),
                .product(name: "Span", package: "span"),
                .product(name: "Benchmark", package: "benchmark"),
                .product(name: "Benchmark Clock", package: "benchmark"),
                .product(
                    name: "Linux Kernel",
                    package: "linux-kernel",
                    condition: .when(platforms: [.linux])
                ),
                .product(
                    name: "Linux Kernel Memory Standard",
                    package: "linux-kernel",
                    condition: .when(platforms: [.linux])
                ),
            ]
        ),
        .testTarget(
            name: "Thread Event Allocation Tests",
            dependencies: [
                .target(name: "Thread"),
                .target(name: "Thread Event"),
                .target(name: "Thread Completion"),
                .product(name: "Cardinal", package: "cardinal"),
                .product(name: "Kernel", package: "kernel"),
                .product(name: "Kernel Event", package: "kernel"),
                .product(
                    name: "Linux Kernel Memory Standard",
                    package: "linux-kernel",
                    condition: .when(platforms: [.linux])
                ),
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
                .product(name: "Kernel Completion", package: "kernel"),
                .product(name: "Kernel Event", package: "kernel"),
                .product(name: "Kernel Thread", package: "kernel"),
                .product(name: "Kernel Test Support", package: "kernel"),
                .product(name: "Benchmark", package: "benchmark"),
                .product(name: "Benchmark Clock", package: "benchmark"),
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
