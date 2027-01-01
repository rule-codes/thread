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
        .library(name: "Thread Completion Stream", targets: ["Thread Completion Stream"]),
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
            traits: ["Deque"]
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
        .package(
            url: "https://github.com/rule-codes/microsoft-windows-32",
            branch: "main",
            traits: [
                "Message",
                .trait(name: "IO", condition: .when(traits: ["Completion"])),
                .trait(name: "StandardLibraryExtensions", condition: .when(traits: ["Completion"])),
            ]
        ),
        .package(url: "https://github.com/rule-codes/span", branch: "main", traits: ["Byte"]),
        .package(url: "https://github.com/rule-codes/byte", branch: "main"),
        .package(url: "https://github.com/rule-codes/stream", branch: "main"),
        .package(url: "https://github.com/rule-codes/benchmark", branch: "main", traits: ["Clock"]),
        .package(url: "https://github.com/rule-codes/product", branch: "main", traits: ["Macro"]),
        .package(url: "https://github.com/rule-codes/standard-library-extensions", branch: "main"),
    ],
    targets: [
        .target(
            name: "Thread",
            dependencies: [
                .product(name: "Cardinal", package: "cardinal"),
                .product(name: "Kernel Memory Allocation Collect", package: "kernel"),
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
                .product(
                    name: "Microsoft Windows 32 Message",
                    package: "microsoft-windows-32",
                    condition: .when(platforms: [.windows])
                ),
                .product(name: "Ordinal", package: "ordinal"),
                .product(name: "Ownership", package: "ownership"),
                .product(name: "Product Macro", package: "product"),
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
                .product(name: "Kernel", package: "kernel", condition: .when(traits: ["Event"])),
                .product(name: "Kernel Event", package: "kernel", condition: .when(traits: ["Event"])),
                .product(name: "IO", package: "io", condition: .when(traits: ["Event"])),
                .product(name: "Async Lifecycle", package: "async", condition: .when(traits: ["Event"])),
                .product(name: "Async Channel", package: "async", condition: .when(traits: ["Event"])),
                .product(name: "Memory", package: "memory", condition: .when(traits: ["Event"])),
                .product(name: "Ownership", package: "ownership", condition: .when(traits: ["Event"])),
                .product(name: "Either", package: "either", condition: .when(traits: ["Event"])),
            ]
        ),
        .target(
            name: "Thread Event Stream",
            dependencies: [
                .target(name: "Thread Event"),
                .product(name: "Byte", package: "byte", condition: .when(traits: ["Event"])),
                .product(name: "Kernel", package: "kernel", condition: .when(traits: ["Event"])),
                .product(name: "Kernel Event", package: "kernel", condition: .when(traits: ["Event"])),
                .product(name: "Stream", package: "stream", condition: .when(traits: ["Event"])),
            ]
        ),
        .testTarget(
            name: "Thread Event Stream Tests",
            dependencies: [
                .target(name: "Thread Event"),
                .target(name: "Thread Event Stream"),
                .product(name: "Byte", package: "byte", condition: .when(traits: ["Event"])),
                .product(name: "Clock Concurrency", package: "clock", condition: .when(traits: ["Event"])),
                .product(name: "Kernel", package: "kernel", condition: .when(traits: ["Event"])),
                .product(name: "Kernel Event", package: "kernel", condition: .when(traits: ["Event"])),
                .product(name: "Stream", package: "stream", condition: .when(traits: ["Event"])),
                .product(name: "Stream Test Support", package: "stream", condition: .when(traits: ["Event"])),
                .product(name: "Standard Library Extensions Test Support", package: "standard-library-extensions", condition: .when(traits: ["Event"])),
            ]
        ),
        .target(
            name: "Thread Completion",
            dependencies: [
                .target(name: "Thread"),
                .target(name: "Thread Lease"),
                .product(name: "Kernel", package: "kernel", condition: .when(traits: ["Completion"])),
                .product(name: "Kernel Completion", package: "kernel", condition: .when(traits: ["Completion"])),
                .product(name: "IO", package: "io", condition: .when(traits: ["Completion"])),
                .product(name: "Buffer", package: "buffer", condition: .when(traits: ["Completion"])),
                .product(name: "Buffer Linear", package: "buffer", condition: .when(traits: ["Completion"])),
                .product(name: "Memory", package: "memory", condition: .when(traits: ["Completion"])),
                .product(name: "Dictionary", package: "dictionary", condition: .when(traits: ["Completion"])),
                .product(name: "Hash Table Indexed", package: "hash-table", condition: .when(traits: ["Completion"])),
                .product(name: "Storage", package: "storage", condition: .when(traits: ["Completion"])),
            ]
        ),
        .target(
            name: "Thread Completion Stream",
            dependencies: [
                .target(name: "Thread Completion"),
                .product(name: "Byte", package: "byte", condition: .when(traits: ["Completion"])),
                .product(name: "Kernel", package: "kernel", condition: .when(traits: ["Completion"])),
                .product(name: "Stream", package: "stream", condition: .when(traits: ["Completion"])),
            ]
        ),
        .testTarget(
            name: "Thread Event Tests",
            dependencies: [
                .target(name: "Thread"),
                .target(name: "Thread Event"),
                .target(name: "Thread Completion"),
                .target(name: "Thread Lease"),
                .product(name: "Kernel", package: "kernel", condition: .when(traits: ["Event", "Completion"])),
                .product(name: "Kernel Completion", package: "kernel", condition: .when(traits: ["Event", "Completion"])),
                .product(name: "Kernel Event", package: "kernel", condition: .when(traits: ["Event", "Completion"])),
                .product(name: "Kernel Thread", package: "kernel", condition: .when(traits: ["Event", "Completion"])),
                .product(name: "Async Channel", package: "async", condition: .when(traits: ["Event", "Completion"])),
                .product(name: "Buffer", package: "buffer", condition: .when(traits: ["Event", "Completion"])),
                .product(name: "Memory", package: "memory", condition: .when(traits: ["Event", "Completion"])),
                .product(name: "Ownership", package: "ownership", condition: .when(traits: ["Event", "Completion"])),
                .product(name: "Span", package: "span", condition: .when(traits: ["Event", "Completion"])),
                .product(name: "Benchmark", package: "benchmark", condition: .when(traits: ["Event", "Completion"])),
                .product(name: "Benchmark Clock", package: "benchmark", condition: .when(traits: ["Event", "Completion"])),
                .product(
                    name: "Linux Kernel",
                    package: "linux-kernel",
                    condition: .when(platforms: [.linux], traits: ["Event", "Completion"])
                ),
                .product(name: "Kernel Test Support", package: "kernel", condition: .when(traits: ["Event", "Completion"])),
                .product(
                    name: "Microsoft Windows 32 Kernel Socket",
                    package: "microsoft-windows-32",
                    condition: .when(platforms: [.windows], traits: ["Event", "Completion"])
                ),
                .product(name: "Standard Library Extensions Test Support", package: "standard-library-extensions", condition: .when(traits: ["Event", "Completion"])),
            ]
        ),
        .testTarget(
            name: "Thread Tests",
            dependencies: [
                .target(name: "Thread"),
                .target(name: "Thread Factory"),
                .product(name: "Clock Concurrency", package: "clock"),
                .product(name: "Either", package: "either"),
                .product(name: "Executor", package: "executor"),
                .product(name: "Kernel Completion", package: "kernel"),
                .product(name: "Kernel Event", package: "kernel"),
                .product(name: "Kernel Thread", package: "kernel"),
                .product(name: "Kernel Test Support", package: "kernel"),
                .product(
                    name: "Microsoft Windows 32 Message",
                    package: "microsoft-windows-32",
                    condition: .when(platforms: [.windows])
                ),
                .product(name: "Stack Atomic", package: "stack"),
                .product(name: "Synchronizer", package: "synchronizer"),
                .product(name: "Standard Library Extensions Test Support", package: "standard-library-extensions"),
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
