import Executor
import Kernel_Test_Support
import Kernel_Thread
import Stack_Atomic
import Synchronization
import Testing

@testable import Thread

extension Thread.Executor.Stealing {
    enum Test {}
}

@Suite
struct `Thread.Executor.Stealing Tests` {}

private final class OneShot: Sendable {
    private let resumed = Atomic<Bool>(false)

    func claim() -> Bool {
        !resumed.exchange(true, ordering: .sequentiallyConsistent)
    }
}

private final class Backlog: Sendable {
    let started = Atomic<Bool>(false)
    let released = Atomic<Bool>(false)
    let completed = Atomic<Int>(0)
}

private func withDeadline<T: Sendable>(
    _ deadline: Swift.Duration = .seconds(15),
    _ operation: @escaping @Sendable () async -> T
) async -> T? {
    let gate = OneShot()
    return await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
        Task {
            let value = await operation()
            if gate.claim() { continuation.resume(returning: value) }
        }
        Task {
            do { try await Task.sleep(for: deadline) } catch {}
            if gate.claim() { continuation.resume(returning: nil) }
        }
    }
}

extension `Thread.Executor.Stealing Tests` {
    @Test
    func `stealing pool creates and shuts down`() {
        let pool = Thread.Executor.Stealing(.init(count: 2))
        pool.shutdown()
    }

    @Test(.timeLimit(.minutes(2)))
    func `more jobs than a worker deque holds all run`() async {
        let pool = Thread.Executor.Stealing(.init(count: 1))
        let backlog = Backlog()
        let blocker = Task(executorPreference: pool) {
            backlog.started.store(true, ordering: .releasing)
            while !backlog.released.load(ordering: .acquiring) {}
        }
        while !backlog.started.load(ordering: .acquiring) {}

        let tasks = (0..<2048).map { _ in
            Task(executorPreference: pool) {
                _ = backlog.completed.add(1, ordering: .relaxed)
            }
        }
        backlog.released.store(true, ordering: .releasing)

        let completed = await withDeadline {
            await blocker.value
            for task in tasks {
                await task.value
            }
            return backlog.completed.load(ordering: .relaxed)
        }
        #expect(completed == 2048)
        pool.shutdown()
    }

    @Test
    func `second shutdown does nothing`() {
        let pool = Thread.Executor.Stealing(.init(count: 2))
        pool.shutdown()
        pool.shutdown()
    }

    @Test
    func `priority defaults to ignored`() {
        let options = Thread.Executor.Stealing.Options(count: 2)
        #expect(options.override == .ignored)
    }

    @Test(.timeLimit(.minutes(1)))
    func `tracked priority runs jobs correctly`() async {
        let pool = Thread.Executor.Stealing(
            .init(count: 2, override: .tracked)
        )
        let result = await Task(executorPreference: pool) { 42 }.value
        #expect(result == 42)
        pool.shutdown()
    }
}

#if !os(Windows)
    extension `Thread.Executor.Stealing Tests` {
        static func plant(on pool: Thread.Executor.Stealing, count: Int, _ ended: Thread.Executor.Test.Ended) async -> Int {
            let arrived = Thread.Executor.Test.Ended()
            let gate = Thread.Executor.Test.Ended()
            return await withTaskGroup(of: Bool.self) { group in
                for _ in 0..<count {
                    group.addTask(executorPreference: pool) {
                        let planted = Thread.Executor.Test.Ending.plant(ended)
                        arrived.signal()
                        return planted && gate.wait(within: 10)
                    }
                }
                if Thread.Executor.Test.Ending.count(arrived, count, within: 10) == count {
                    for _ in 0..<count { gate.signal() }
                }
                var planted = 0
                for await done in group where done { planted += 1 }
                return planted
            }
        }

        @Test(.timeLimit(.minutes(1)))
        func `each stealing pool's threads live while it is held and end when its last reference goes, without shutdown`() async {
            let ended = Thread.Executor.Test.Ended()
            var held = (0..<10).map { _ in Thread.Executor.Stealing(.init(count: 4)) }
            for pool in held {
                #expect(await Self.plant(on: pool, count: 4, ended) == 4)
            }
            #expect(Thread.Executor.Test.Ending.count(ended, 1, within: 0) == 0)
            held.removeAll()
            #expect(Thread.Executor.Test.Ending.count(ended, 40, within: 10) == 40)
        }
    }
#endif

extension `Thread.Executor.Stealing Tests` {
    @Test(.timeLimit(.minutes(2)))
    func `each task the pool is given is one hop`() async {
        let pool = Thread.Executor.Stealing(.init(count: 2))
        let earlier = pool.hops.capture()
        for _ in 0..<100 {
            await Task(executorPreference: pool) {}.value
        }
        #expect(pool.hops.since(earlier) >= 100)
        pool.shutdown()
    }
}

private final class Inline: TaskExecutor {
    func enqueue(_ job: consuming ExecutorJob) {
        unsafe job.runSynchronously(on: asUnownedTaskExecutor())
    }
}

private final class Rendezvous: Sendable {
    let arrived = Atomic<Int>(0)
    let parties: Int

    init(parties: Int) {
        self.parties = parties
    }

    func meet() -> Bool {
        _ = arrived.add(1, ordering: .sequentiallyConsistent)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        while arrived.load(ordering: .sequentiallyConsistent) < parties {
            if clock.now > deadline { return false }
        }
        return true
    }
}

extension `Thread.Executor.Stealing Tests` {
    @Test(.timeLimit(.minutes(2)))
    func `each job runs once under many producers and spawning workers`() async {
        let pool = Thread.Executor.Stealing(.init(count: 4))
        let producers = 8
        let perProducer = 500
        // SAFETY: a Mutex, not an actor: it guards only short appends and reads of this record, none across an await; no atomic holds a collection.
        let runs = Mutex([Int](repeating: 0, count: producers * perProducer * 2))
        await withTaskGroup(of: Void.self) { group in
            for producer in 0..<producers {
                group.addTask {
                    var tasks: [Task<Void, Never>] = []
                    for index in 0..<perProducer {
                        let slot = (producer * perProducer + index) * 2
                        tasks.append(
                            Task(executorPreference: pool) {
                                runs.withLock { $0[slot] += 1 }
                                await Task(executorPreference: pool) {
                                    runs.withLock { $0[slot + 1] += 1 }
                                }.value
                            }
                        )
                    }
                    for task in tasks { await task.value }
                }
            }
        }
        let counts = runs.withLock { $0 }
        #expect(counts.allSatisfy { $0 == 1 })
        pool.shutdown()
    }

    @Test(.timeLimit(.minutes(2)))
    func `a job spawned on a worker runs on that worker when nobody steals it`() async {
        let pool = Thread.Executor.Stealing(.init(count: 2))
        let backlog = Backlog()
        let blocker = Task(executorPreference: pool) {
            backlog.started.store(true, ordering: .releasing)
            while !backlog.released.load(ordering: .acquiring) {}
        }
        while !backlog.started.load(ordering: .acquiring) {}

        let workers = await Task(executorPreference: pool) { () -> (Int?, Int?) in
            let parent = pool.crew.current.map { Int($0.worker.id.ordinal.rawValue) }
            let child = await Task(executorPreference: pool) {
                pool.crew.current.map { Int($0.worker.id.ordinal.rawValue) }
            }.value
            return (parent, child)
        }.value
        backlog.released.store(true, ordering: .releasing)
        await blocker.value

        #expect(workers.0 != nil)
        #expect(workers.0 == workers.1)
        pool.shutdown()
    }

    @Test(.timeLimit(.minutes(2)))
    func `no worker sleeps while a job waits`() async {
        let count = 4
        let pool = Thread.Executor.Stealing(.init(count: 4))
        for round in 0..<100 {
            let rendezvous = Rendezvous(parties: count)
            let met: Bool =
                if round.isMultiple(of: 2) {
                    await withTaskGroup(of: Bool.self) { group in
                        for _ in 0..<count {
                            group.addTask(executorPreference: pool) { rendezvous.meet() }
                        }
                        var all = true
                        for await one in group { all = all && one }
                        return all
                    }
                } else {
                    await Task(executorPreference: pool) {
                        let children = (1..<count).map { _ in
                            Task(executorPreference: pool) { rendezvous.meet() }
                        }
                        var all = rendezvous.meet()
                        for child in children { all = await child.value && all }
                        return all
                    }.value
                }
            #expect(met, "round \(round): not every worker took a waiting job")
            if !met { break }
            do { try await Task.sleep(for: .milliseconds(2)) } catch {}
        }
        pool.shutdown()
    }
}

extension `Thread.Executor.Stealing Tests` {

    @Test(.timeLimit(.minutes(2)))
    func `timed jobs that fall due together run on as many threads as the pool has`() async {
        let count = 3
        let pool = Thread.Executor.Stealing(.init(count: 3))
        for round in 0..<20 {
            let rendezvous = Rendezvous(parties: count)
            let clock = ContinuousClock()
            let due = clock.now.advanced(by: .milliseconds(5))
            let jobs = await Task(executorPreference: pool) {
                (0..<count).map { _ in
                    let hand = Thread.Executor.Test.Hand(then: Inline()) { job in
                        pool.enqueue(ExecutorJob(job), at: due, clock: clock)
                    }
                    return Task(executorPreference: hand) { rendezvous.meet() }
                }
            }.value
            var met = true
            for job in jobs { met = await job.value && met }
            #expect(met, "round \(round): a due job waited while a thread of the pool slept")
            if !met { break }
        }
        pool.shutdown()
    }

    @Test(.timeLimit(.minutes(2)))
    func `jobs that one worker takes from the inbox together run on as many threads as the pool has`() async {
        let count = 3
        let pool = Thread.Executor.Stealing(.init(count: 3))
        for round in 0..<20 {
            let rendezvous = Rendezvous(parties: count)
            let jobs = await Task(executorPreference: pool) {
                (0..<count).map { _ in
                    let hand = Thread.Executor.Test.Hand(then: Inline()) { job in
                        _ = pool.crew.inbox.push(.init(job))
                    }
                    return Task(executorPreference: hand) { rendezvous.meet() }
                }
            }.value
            var met = true
            for job in jobs { met = await job.value && met }
            #expect(met, "round \(round): a job waited while a thread of the pool slept")
            if !met { break }
        }
        pool.shutdown()
    }
}

extension `Thread.Executor.Stealing Tests` {

    @Test(.timeLimit(.minutes(1)))
    func `a job that comes after a worker's last look and before its sleep wakes the worker`() {
        let crew = Thread.Executor.Stealing.Crew(workers: [], timed: .init(), followsOverride: false)
        let kept = Kept()
        Self.schedule(on: crew, kept: kept, after: .seconds(10))
        let start = ContinuousClock.now
        let slept = crew.sleep {
            crew.notify()
            return false
        }
        #expect(slept)
        #expect(ContinuousClock.now - start < .seconds(5))
        Self.run(of: crew, kept: kept)
    }

    @Test(.timeLimit(.minutes(1)))
    func `high jobs run before an earlier low job, which runs within the fairness bound`() async {
        let pool = Thread.Executor.Stealing(.init(count: 1))
        let order = Thread.Executor.Test.Order()
        let hold = await order.hold { Task(executorPreference: pool) { order.hold() } }
        let queued = Thread.Executor.Test.Queued(pool)
        let tasks = await order.enqueue(
            high: 40,
            queued: { queued.count },
            start: { id, priority in Task(executorPreference: queued, priority: priority) { order.mark(id) } }
        )
        order.release()
        await Thread.Executor.Test.Order.until { order.ran.count == 41 }
        #expect(order.isFair)
        await hold.value
        for task in tasks { await task.value }
        pool.shutdown()
    }

    @Test(.timeLimit(.minutes(1)))
    func `a thief takes from its victim's highest band first`() async {
        let pool = Thread.Executor.Stealing(.init(count: 2))
        let order = Thread.Executor.Test.Order()
        let thief = Thread.Executor.Test.Order()
        let victim = Task(executorPreference: pool) {
            thief.awaitHold()
            for id in 0..<3 {
                _ = Task(executorPreference: pool, priority: .background) { order.mark(id) }
            }
            _ = Task(executorPreference: pool, priority: .high) { order.mark(3) }
            thief.release()
            order.awaitMark()
        }
        let held = Task(executorPreference: pool) { thief.hold() }
        await Thread.Executor.Test.Order.until { order.ran.count == 4 }
        #expect(order.ran.first == 3)
        await victim.value
        await held.value
        pool.shutdown()
    }
}

extension `Thread.Executor.Stealing Tests` {

    @Test(.timeLimit(.minutes(1)))
    func `isolation holds on a worker thread only`() async {
        let pool = Thread.Executor.Stealing(.init(count: 2))
        #expect(pool.isIsolatingCurrentContext() == false)
        let inside = await Task(executorPreference: pool) { () -> Bool? in
            return pool.isIsolatingCurrentContext()
        }.value
        #expect(inside == true)
        pool.shutdown()
    }

    @Test(.timeLimit(.minutes(1)))
    func `isolation holds on the threads of the pool that is asked, not on those of another`() async {
        let pool = Thread.Executor.Stealing(.init(count: 1))
        let other = Thread.Executor.Stealing(.init(count: 1))
        let inside = await Task(executorPreference: pool) { other.isIsolatingCurrentContext() }.value
        #expect(inside == false)
        pool.shutdown()
        other.shutdown()
    }

    @Test
    func `a program may hold more crews than a process has thread-local slots`() {
        let crews = (0..<1100).map { _ in
            Thread.Executor.Stealing.Crew(workers: [], timed: .init(), followsOverride: false)
        }
        #expect(crews.allSatisfy { $0.current == nil })
    }

    @Test(.timeLimit(.minutes(1)))
    func `a pool asked for no threads has one, which runs its jobs`() async {
        let pool = Thread.Executor.Stealing(.init(count: 0))
        #expect(pool.count == 1)
        #expect(pool.affinities.count == 1)
        #expect(await Task(executorPreference: pool) { 42 }.value == 42)
        pool.shutdown()
    }
}

// SAFETY: it holds the pool without a retain, so that the jobs it forwards do not keep the pool alive; a job runs only while the pool drains.
@safe private final class Forward: TaskExecutor {
    let pool: Unmanaged<Thread.Executor.Stealing>

    init(_ pool: Thread.Executor.Stealing) {
        unsafe self.pool = Unmanaged.passUnretained(pool)
    }

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        unsafe pool._withUnsafeGuaranteedRef { $0.enqueue(job) }
    }
}

private final class Dropped: Sendable {
    let flag = Atomic<Bool>(false)
}

extension `Thread.Executor.Stealing Tests` {
    fileprivate static func drain(on pool: Thread.Executor.Stealing, holding dropped: Dropped?) -> [Task<Void, Never>] {
        let forward = Forward(pool)
        if let dropped {
            Task(executorPreference: pool) {
                while !dropped.flag.load(ordering: .acquiring) { await Task.yield() }
            }
        }
        return (0..<16).map { _ in
            Task(executorPreference: forward) {
                for _ in 0..<8 { await Task.yield() }
            }
        }
    }

    @Test(.timeLimit(.minutes(5)))
    func `a pool whose last reference goes while its jobs still drain ends without a trap`() async {
        for round in 0..<1000 {
            let dropped = Dropped()
            var pool: Thread.Executor.Stealing? = Thread.Executor.Stealing(.init(count: 4))
            let draining = pool.map { Self.drain(on: $0, holding: round.isMultiple(of: 2) ? dropped : nil) } ?? []
            pool = nil
            dropped.flag.store(true, ordering: .releasing)
            for task in draining { await task.value }
        }
    }
}

extension `Thread.Executor.Stealing Tests` {
    @Test(.timeLimit(.minutes(1)))
    func `a pool whose last reference goes off its workers has stopped each worker when that ends`() {
        for round in 0..<100 {
            var pool: Thread.Executor.Stealing? = Thread.Executor.Stealing(.init(count: 4))
            let crew = pool?.crew
            pool = nil
            let stopped = crew?.workers.allSatisfy { $0.exited.load(ordering: .acquiring) } == true
            #expect(stopped, "round \(round): a worker still ran after the pool's deinit")
            if !stopped { break }
        }
    }
}

extension `Thread.Executor.Stealing Tests` {

    private static func names(_ options: Kernel.Thread.Spawn.Options) async -> Set<Swift.String?> {
        let executor = Thread.Executor.Stealing(.init(count: 2, thread: options))
        let first = Thread.Gate()
        let second = Thread.Gate()
        async let one = Task(executorPreference: executor) {
            first.open()
            second.wait()
            return Kernel.Thread.Test.name()
        }.value
        async let two = Task(executorPreference: executor) {
            second.open()
            first.wait()
            return Kernel.Thread.Test.name()
        }.value
        let names = await Set([one, two])
        executor.shutdown()
        return names
    }

    @Test(.timeLimit(.minutes(1)))
    func `the threads of one executor have different names`() async {
        let names = await Self.names(.init(name: "a-long-worker-name"))
        #if os(Linux)
            #expect(names == ["a-long-worker-0", "a-long-worker-1"])
        #else
            #expect(names == ["a-long-worker-name-0", "a-long-worker-name-1"])
        #endif
    }

    @Test(.timeLimit(.minutes(1)))
    func `an executor made without options names its threads stealing`() async {
        let names = await Self.names(.init())
        #expect(names == ["stealing-0", "stealing-1"])
    }

    @Test(.timeLimit(.minutes(1)))
    func `a job of a worker recurses deeper than the default stack on a larger one`() async {
        let executor = Thread.Executor.Stealing(.init(count: 1, thread: .init(stack: .init(size: 67_108_864))))
        let depth = await Task(executorPreference: executor) { Thread.Executor.Test.Descent.descend(32 << 20) }.value
        #expect(depth > 0)
        executor.shutdown()
    }
}

extension `Thread.Executor.Stealing Tests` {

    private final class Kept: TaskExecutor {
        // SAFETY: enqueue is synchronous and may run on any thread, so no actor can hold the jobs.
        let jobs = Mutex<[UnownedJob]>([])

        func enqueue(_ job: consuming ExecutorJob) {
            let job = UnownedJob(job)
            jobs.withLock { $0.append(job) }
        }
    }

    private static func schedule(on crew: Thread.Executor.Stealing.Crew, kept: Kept, after delay: Swift.Duration) {
        Task(executorPreference: kept) {}
        if let job = kept.jobs.withLock({ $0.last }) {
            crew.schedule(job, at: .init(after: delay, clock: ContinuousClock()), tolerance: .zero)
        }
    }

    private static func run(of crew: Thread.Executor.Stealing.Crew, kept: Kept) {
        crew.flush { job in unsafe job.runSynchronously(on: kept.asUnownedTaskExecutor()) }
    }

    private static func owner(running kept: Kept) -> Thread.Executor.Stealing.Worker.Owner {
        let worker = Thread.Executor.Stealing.Worker(id: 0)
        return unsafe Thread.Executor.Stealing.Worker.Owner(
            worker: worker,
            crew: Thread.Executor.Stealing.Crew(workers: [worker], timed: .init(), followsOverride: false),
            executor: UnownedTaskExecutor(ordinary: kept),
            deques: Thread.Executor.Stealing.Worker.empty()
        )
    }

    @Test
    func `a low job that ran gives the high jobs after it their full turn again`() {
        let kept = Kept()
        let order = Thread.Executor.Test.Order()
        for id in 0..<10 { Task(executorPreference: kept, priority: .high) { order.mark(id) } }
        for id in 100..<102 { Task(executorPreference: kept, priority: .background) { order.mark(id) } }
        for id in 10..<30 { Task(executorPreference: kept, priority: .high) { order.mark(id) } }
        let jobs = kept.jobs.withLock { $0 }
        let owner = Self.owner(running: kept)
        for job in jobs[..<12] { #expect(owner.push(job) == nil) }
        while order.ran.count < 11, let job = owner.next() { owner.run(job) }
        #expect(order.ran == (0..<10).reversed() + [101])
        for job in jobs[12...] { #expect(owner.push(job) == nil) }
        owner.drain()
        #expect(order.ran.firstIndex(of: 100) == 11 + Thread.Executor.Stealing.Worker.Owner.fairness)
        #expect(order.ran.count == 32)
    }

    @Test(.timeLimit(.minutes(1)))
    func `due jobs that neither a worker's deque nor a closed inbox takes still run`() async {
        let kept = Kept()
        let ran = Atomic<Int>(0)
        let tasks = (0..<1100).map { _ in
            Task(executorPreference: kept) { _ = ran.wrappingAdd(1, ordering: .relaxed) }
        }
        let owner = Self.owner(running: kept)
        #expect(owner.crew.close())
        while !kept.jobs.withLock({ $0.isEmpty }) {
            let jobs = kept.jobs.withLock { jobs in
                defer { jobs.removeAll() }
                return jobs
            }
            for job in jobs {
                owner.crew.schedule(job, at: .continuous(Clock.Continuous.now), tolerance: .zero)
            }
            owner.drain()
        }
        for task in tasks { await task.value }
        #expect(ran.load(ordering: .relaxed) == 1100)
    }

    @Test(.timeLimit(.minutes(1)))
    func `a pool that one of its own jobs shuts down ends its threads and returns`() async {
        let pool = Thread.Executor.Stealing(.init(count: 2))
        let runtime = await Task(executorPreference: pool) {
            pool.shutdown()
            return pool.runtime
        }.value
        #expect(runtime == .draining)
        await Thread.Executor.Test.Order.until { pool.runtime == .terminated }
        #expect(pool.runtime == .terminated)
    }

    @Test
    func `a timed job that comes after shutdown stops the process, which names the executor`() async {
        await Thread.Executor.Test.Turn.exit.take()
        defer { Thread.Executor.Test.Turn.exit.give() }

        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let pool = Thread.Executor.Stealing(.init(count: 1))
            pool.shutdown()
            let hand = Thread.Executor.Test.Hand { job in
                pool.enqueue(ExecutorJob(job), after: .zero, clock: ContinuousClock())
            }
            await Task(executorPreference: hand) {}.value
        }
        if _isDebugAssertConfiguration() {
            let message = result.map { Swift.String(decoding: $0.standardErrorContent, as: UTF8.self) } ?? ""
            #expect(message.contains("Thread.Executor.Stealing.enqueue(_:) after shutdown() closed its inbox"))
        }
    }
}

extension `Thread.Executor.Stealing Tests` {

    @Test(.timeLimit(.minutes(1)))
    func `wakes that no worker waits for do not cut a later sleep short`() {
        let crew = Thread.Executor.Stealing.Crew(workers: [], timed: .init(), followsOverride: false)
        #expect(
            !crew.sleep {
                crew.notify()
                return true
            }
        )
        #expect(
            crew.sleep {
                crew.notify()
                crew.notify()
                return false
            }
        )
        let kept = Kept()
        let start = Clock.Continuous.now
        Self.schedule(on: crew, kept: kept, after: .milliseconds(50))
        #expect(crew.sleep { false })
        #expect(Clock.Continuous.now.offset - start.offset >= .milliseconds(50))
        Self.run(of: crew, kept: kept)
    }

    @Test(.timeLimit(.minutes(1)), .bug("https://github.com/rule-codes/Issues/issues/412"))
    func `a timed job from a worker that stays busy runs at its time on a sleeping worker`() async {
        let pool = Thread.Executor.Stealing(.init(count: 3))
        let far = Thread.Executor.Test.Hand(then: pool) { job in
            pool.enqueue(ExecutorJob(job), after: .seconds(3600), clock: ContinuousClock())
        }
        var waiting: Task<Void, Never>?
        for round in 0..<10 {
            let ran = Atomic<Bool>(false)
            let (seen, job) = await Task(executorPreference: pool) {
                let hand = Thread.Executor.Test.Hand(then: Inline()) { job in
                    pool.enqueue(ExecutorJob(job), after: .milliseconds(5), clock: ContinuousClock())
                }
                let job = Task(executorPreference: hand) { ran.store(true, ordering: .releasing) }
                let clock = ContinuousClock()
                let limit = clock.now.advanced(by: .seconds(3))
                while !ran.load(ordering: .acquiring), clock.now < limit {}
                return (ran.load(ordering: .acquiring), job)
            }.value
            await job.value
            #expect(seen, "round \(round): a due job waited for the busy worker that scheduled it")
            if !seen { break }
            if round == 4 {
                waiting = Task(executorPreference: far) {}
                do { try await Task.sleep(for: .milliseconds(20)) } catch {}
            }
        }
        pool.shutdown()
        await waiting?.value
    }

    @Test(.timeLimit(.minutes(1)))
    func `a keeper that is called away calls a sleeper to keep the time in its place`() async throws {
        let kept = Kept()
        var handed = false
        for _ in 0..<20 where !handed {
            let crew = Thread.Executor.Stealing.Crew(workers: [], timed: .init(), followsOverride: false)
            Self.schedule(on: crew, kept: kept, after: .seconds(3600))
            let first = Thread.Gate()
            let second = Thread.Gate()
            let called = Atomic<Bool>(false)
            let keeper = Kernel.Thread.trap(.init(), crew) { crew in
                first.open()
                _ = crew.sleep { false }
            }
            first.wait()
            try await Task.sleep(for: .milliseconds(10))
            Self.schedule(on: crew, kept: kept, after: .seconds(7200))
            let sleeper = Kernel.Thread.trap(.init(), crew) { crew in
                crew.notify()
                _ = crew.sleep { false }
                called.store(true, ordering: .releasing)
                second.open()
            }
            try await Task.sleep(for: .milliseconds(100))
            handed = called.load(ordering: .acquiring)
            crew.end()
            try keeper.join()
            try sleeper.join()
            Self.run(of: crew, kept: kept)
            kept.jobs.withLock { $0.removeAll() }
        }
        #expect(handed, "no sleeper was called when the keeper was called away")
    }

    @Test(.timeLimit(.minutes(1)))
    func `two timed jobs that fall due together run on two workers`() async {
        let pool = Thread.Executor.Stealing(.init(count: 2))
        let rendezvous = Rendezvous(parties: 2)
        let instant = ContinuousClock.now.advanced(by: .milliseconds(50))
        let jobs = (0..<2).map { _ in
            let hand = Thread.Executor.Test.Hand(then: pool) { job in
                pool.enqueue(ExecutorJob(job), at: instant, clock: ContinuousClock())
            }
            return Task(executorPreference: hand) { rendezvous.meet() }
        }
        for job in jobs { #expect(await job.value) }
        pool.shutdown()
    }

    @Test
    func `a pool follows an override only when its options ask for it`() {
        let tracked = Thread.Executor.Stealing(.init(count: 1, override: .tracked))
        let ignored = Thread.Executor.Stealing(.init(count: 1))
        #expect(tracked.crew.followsOverride)
        #expect(!ignored.crew.followsOverride)
        tracked.shutdown()
        ignored.shutdown()
    }

    @Test(.timeLimit(.minutes(1)))
    func `a pool that its own job lets go runs the jobs it still holds before it is gone`() async {
        let held = Mutex<Thread.Executor.Stealing?>(Thread.Executor.Stealing(.init(count: 1)))
        let forward = held.withLock { $0.map { Forward($0) } }
        guard let forward else { return }
        let ran = Atomic<Bool>(false)
        let earlier = Task(executorPreference: forward) {
            Task(executorPreference: forward) { ran.store(true, ordering: .releasing) }
            _ = held.withLock { $0.take() }
            return ran.load(ordering: .acquiring)
        }
        #expect(await earlier.value)
    }

    @Test(.timeLimit(.minutes(1)))
    func `a job that a worker gives a pool whose queues are full and closed runs at once`() async {
        let pool = Thread.Executor.Stealing(.init(count: 1))
        let ran = Atomic<Int>(0)
        let atOnce = await Task(executorPreference: pool) {
            #expect(pool.crew.close())
            for _ in 0..<1030 {
                Task(executorPreference: pool) { _ = ran.wrappingAdd(1, ordering: .relaxed) }
            }
            return ran.load(ordering: .relaxed)
        }.value
        #expect(atOnce == 6)
        pool.shutdown()
        #expect(ran.load(ordering: .relaxed) == 1030)
    }

    @Test(.timeLimit(.minutes(1)))
    func `a timed job counts as one hop, from outside the pool and from its own worker`() async {
        let pool = Thread.Executor.Stealing(.init(count: 1))
        let hand = { @Sendable in
            Thread.Executor.Test.Hand(then: pool) { job in
                pool.enqueue(ExecutorJob(job), after: .seconds(3600), clock: ContinuousClock())
            }
        }
        let earlier = pool.hops.capture()
        let outside = Task(executorPreference: hand()) {}
        #expect(pool.hops.since(earlier) == 1)
        let inside = await Task(executorPreference: pool) {
            let earlier = pool.hops.capture()
            let own = Task(executorPreference: hand()) {}
            #expect(pool.hops.since(earlier) == 1)
            return own
        }.value
        pool.shutdown()
        await outside.value
        await inside.value
    }
}
