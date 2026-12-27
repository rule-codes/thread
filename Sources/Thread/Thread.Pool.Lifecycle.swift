internal import Clock_Concurrency
internal import Synchronizer

extension Thread.Pool {

    @usableFromInline final class Lifecycle: Sendable {
        // SAFETY: wait() parks the thread that shuts the pool down until the count of running operations is zero, and only a blocking synchronizer's condition can park a thread; a Mutex has no condition to wait on.
        private let state: Synchronizer.Owning<1, State>
        private let maximum: Int
        private let clock: Clock.`Any`<Swift.Duration>

        init(admitted: Int, maximum: Int, clock: Clock.`Any`<Swift.Duration>) {
            self.state = .init(State(free: admitted))
            self.maximum = maximum
            self.clock = clock
        }
    }
}

extension Thread.Pool.Lifecycle {

    var waiting: Int {
        state.synchronize { state in state.waiting.count }
    }

    func deadline(after timeout: Swift.Duration?) -> Clock.`Any`<Swift.Duration>.Instant? {
        guard let timeout else { return nil }
        return clock.now.advanced(by: timeout)
    }

    func reserve() throws(Thread.Pool.Error) {
        let maximum = self.maximum
        try state.synchronize { (state: inout State) throws(Thread.Pool.Error) in
            guard state.open else { throw .shutdown }
            guard state.count < maximum else { throw .capacity }
            state.count += 1
        }
    }

    func submit(_ id: ObjectIdentifier, _ delivery: Delivery, cancelled: Bool) -> Bool {
        let (starts, refusal, replaced) = state.synchronize {
            state -> (Bool, Thread.Pool.Error?, Task<Void, Never>?) in
            guard state.open, !cancelled else {
                state.count -= 1
                return (false, state.open ? .cancelled : .shutdown, nil)
            }
            precondition(state.deliveries[id] == nil, "Thread-pool delivery identity reused")
            state.deliveries[id] = delivery
            let replaced = delivery.deadline.flatMap { arm(&state, until: $0) }
            guard state.free > 0 else {
                state.waiting.append(id)
                return (false, nil, replaced)
            }
            state.free -= 1
            return (true, nil, replaced)
        }
        replaced?.cancel()
        if let refusal {
            delivery.continuation.resume(returning: refusal)
            broadcastWhenIdle()
        }
        return starts
    }

    func resolve(
        _ id: ObjectIdentifier
    ) -> CheckedContinuation<Thread.Pool.Error?, Never>? {
        let (continuation, waited) = state.synchronize {
            state -> (CheckedContinuation<Thread.Pool.Error?, Never>?, Bool) in
            guard let delivery = state.deliveries.removeValue(forKey: id) else { return (nil, false) }
            return (delivery.continuation, withdraw(&state, id))
        }
        if waited {
            broadcastWhenIdle()
        }
        return continuation
    }

    func finish() -> (any Thread.Pool.Work)? {
        let next = state.synchronize { state -> (any Thread.Pool.Work)? in
            state.count -= 1
            precondition(state.count >= 0, "Thread-pool releases outnumber reservations")
            guard !state.waiting.isEmpty else {
                state.free += 1
                return nil
            }
            let id = state.waiting.removeFirst()
            return state.deliveries[id]?.work
        }
        broadcastWhenIdle()
        return next
    }

    func close() -> [CheckedContinuation<Thread.Pool.Error?, Never>] {
        let (continuations, timer) = state.synchronize { state in
            state.open = false
            let continuations = state.deliveries.values.map(\.continuation)
            state.deliveries.removeAll(keepingCapacity: true)
            state.count -= state.waiting.count
            state.waiting.removeAll()
            let timer = state.timer.take()
            return (continuations, timer)
        }
        timer?.task.cancel()
        return continuations
    }

    func wait() {
        state.wait(condition: 0) { state in state.count == 0 ? () : nil }
    }

    private func broadcastWhenIdle() {
        if state.synchronize({ state in state.count == 0 }) {
            state.broadcast(condition: 0)
        }
    }

    private func withdraw(_ state: inout State, _ id: ObjectIdentifier) -> Bool {
        guard let index = state.waiting.firstIndex(of: id) else { return false }
        state.waiting.remove(at: index)
        state.count -= 1
        return true
    }

    private func arm(_ state: inout State, until: Clock.`Any`<Swift.Duration>.Instant) -> Task<Void, Never>? {
        if let timer = state.timer, timer.until <= until { return nil }
        let replaced = state.timer?.task
        state.generation += 1
        let generation = state.generation
        state.timer = Timer(
            generation: generation,
            until: until,
            task: Task { @concurrent in await self.keep(generation) }
        )
        return replaced
    }

    private func keep(_ generation: UInt64) async {
        while let until = state.synchronize({ state in state.timer?.generation == generation ? state.timer?.until : nil }) {
            do {
                try await clock.sleep(until: until, tolerance: nil)
            } catch {
                disarm(generation)
                return
            }
            expire(generation, through: until)
        }
    }

    private func disarm(_ generation: UInt64) {
        state.synchronize { state in
            guard state.timer?.generation == generation else { return }
            state.timer = nil
        }
    }

    private func expire(_ generation: UInt64, through until: Clock.`Any`<Swift.Duration>.Instant) {
        let expired = state.synchronize { state -> [CheckedContinuation<Thread.Pool.Error?, Never>] in
            guard state.timer?.generation == generation else { return [] }
            var expired: [CheckedContinuation<Thread.Pool.Error?, Never>] = []
            var next: Clock.`Any`<Swift.Duration>.Instant?
            for (id, delivery) in state.deliveries {
                guard let deadline = delivery.deadline else { continue }
                if deadline <= until {
                    state.deliveries[id] = nil
                    _ = withdraw(&state, id)
                    expired.append(delivery.continuation)
                } else {
                    next = min(next ?? deadline, deadline)
                }
            }
            if let next {
                state.timer?.until = next
            } else {
                state.timer = nil
            }
            return expired
        }
        for continuation in expired {
            continuation.resume(returning: .timeout)
        }
        broadcastWhenIdle()
    }
}
