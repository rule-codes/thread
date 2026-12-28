# thread

Use this package when you work with real threads rather than tasks.

Class: composition.

Licence: AGPL 3.0 only, or the [commercial licence](https://rule.codes/licence), from €2,000 a year.

## Install

- `.package(url: "https://github.com/rule-codes/thread", branch: "main")`
- `.product(name: "Thread", package: "thread")`
- `.product(name: "Thread Event", package: "thread")`, which needs `traits: ["Event"]` on the `.package` line
- `.product(name: "Thread Event Stream", package: "thread")`
- `.product(name: "Thread Completion", package: "thread")`, which needs `traits: ["Completion"]` on the `.package` line
- `.product(name: "Thread Completion Stream", package: "thread")`
- `.product(name: "Thread Lease", package: "thread")`, which needs `traits: ["Lease"]` on the `.package` line
- `.product(name: "Thread Factory", package: "thread")`

Module `Async` here has the same name as the one of vapor/core; to use both, write:

`.product(name: "Async", package: "core", moduleAliases: ["Async": "VaporAsync"])`

Module `Either` here has the same name as the one of pointfreeco/swift-prelude; to use both, write:

`.product(name: "Either", package: "swift-prelude", moduleAliases: ["Either": "PointFreeEither"])`

Module `Path` here has the same name as the one of mxcl/path.swift; to use both, write:

`.product(name: "Path", package: "path.swift", moduleAliases: ["Path": "MXPath"])`

Module `Path` here has the same name as the one of mxcl/swift-sh, and no alias is known to build both into one app.

Module `Storage` here has the same name as the one of supabase/supabase-swift; to use both, write:

`.product(name: "Storage", package: "supabase-swift", moduleAliases: ["Storage": "SupabaseStorage"])`

Module `Tagged` here has the same name as the one of pointfreeco/swift-tagged; to use both, write:

`.product(name: "Tagged", package: "swift-tagged", moduleAliases: ["Tagged": "PointFreeTagged"])`

Module `XML` here has the same name as the one of apple/swift-mmio, and no alias is known to build both into one app.

## Products

- `Thread` (library)
- `Thread Event` (library)
- `Thread Event Stream` (library)
- `Thread Completion` (library)
- `Thread Completion Stream` (library)
- `Thread Lease` (library)
- `Thread Factory` (library)

## Traits

- `Lease`
- `Event`
- `Completion`

## Platforms

- macOS 27
- iOS 27
- tvOS 27
- watchOS 27
- visionOS 27

## Interface

### Thread

- `Thread` (enum)
- `Thread.Actor` (class)
- `Thread.Actor.Error` (enum)
- `Thread.Executor` (class)
- `Thread.Executor.Completion` (class)
- `Thread.Executor.Completion.Outcome` (enum)
- `Thread.Executor.Cooperative` (class)
- `Thread.Executor.Main` (class)
- `Thread.Executor.Mode` (enum)
- `Thread.Executor.Override` (enum)
- `Thread.Executor.Polling` (class)
- `Thread.Executor.Polling.Outcome` (enum)
- `Thread.Executor.Sharded` (class)
- `Thread.Executor.Sharded.Options` (struct)
- `Thread.Executor.Stealing` (class)
- `Thread.Executor.Stealing.Options` (struct)
- `Thread.Executor.Timed` (enum)
- `Thread.Executor.Timed.Count` (class)
- `Thread.Executor.Wait` (enum)
- `Thread.Executor.Wait.Condvar` (class)
- `Thread.Executor.Wait.Condvar.Wake` (enum)
- `Thread.Executor.Wait.Event` (enum)
- `Thread.Executor.Wait.Event.Source` (struct)
- `Thread.Gate` (class)
- `Thread.Pool` (struct)
- `Thread.Pool.Error` (enum)
- `Thread.Pool.Options` (struct)
- `Thread.Timeout` (enum)
- `Thread.Timeout.Measure` (enum)
- `Thread.Timeout.Timer` (class)
- `Thread.Watch` (class)

### Thread_Completion

- `POSIX.Kernel.Completion.Actor` (class)
- `POSIX.Kernel.Completion.Actor.Series` (class)
- `POSIX.Kernel.Completion.Entry` (struct)
- `POSIX.Kernel.Completion.Failure` (enum)

### Thread_Event

- `POSIX.Kernel.Event.Actor` (class)
- `POSIX.Kernel.Event.Actor.Registration` (struct)
- `POSIX.Kernel.Event.Error` (enum)
- `POSIX.Kernel.Event.Failure` (typealias)
- `POSIX.Kernel.Event.Registration` (class)

### Thread_Event_Stream

- `ISO.9945.Kernel.Descriptor.Reader` (struct)
- `ISO.9945.Kernel.Descriptor.Writer` (struct)

### Thread_Factory

- `Thread.Executor.Factory` (enum)

### Thread_Lease

- `POSIX.Kernel.Lease` (struct)
- `POSIX.Kernel.Lease.Error` (enum)
