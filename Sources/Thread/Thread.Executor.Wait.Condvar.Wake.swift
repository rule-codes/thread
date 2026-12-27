public import Property
internal import Synchronizer

extension Thread.Executor.Wait.Condvar {

    @frozen public enum Wake {}
}

extension Thread.Executor.Wait.Condvar {

    public var wake: Property<Wake, Thread.Executor.Wait.Condvar> {
        Property(self)
    }
}

extension Property where Tag == Thread.Executor.Wait.Condvar.Wake, Base == Thread.Executor.Wait.Condvar {

    public func callAsFunction() {
        base.sync.signal(condition: 0)
    }

    public func all() {
        base.sync.broadcast(condition: 0)
    }
}
