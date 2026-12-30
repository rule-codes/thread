import Synchronization

extension Thread.Executor {

    static func fence() {
        atomicMemoryFence(ordering: .sequentiallyConsistent)
    }
}
