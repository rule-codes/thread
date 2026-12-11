extension Thread.Semaphore {

    @frozen public struct Shutdown: Sendable {
        @usableFromInline
        let semaphore: Thread.Semaphore

        @usableFromInline
        init(semaphore: Thread.Semaphore) {
            self.semaphore = semaphore
        }
    }
}

extension Thread.Semaphore {

    public var shutdown: Shutdown { Shutdown(semaphore: self) }
}

extension Thread.Semaphore.Shutdown {

    public func callAsFunction() {
        semaphore._shutdown()
    }

    public func wait() {
        semaphore._wait()
    }
}
