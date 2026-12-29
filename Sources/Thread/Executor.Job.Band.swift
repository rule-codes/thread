import Executor

extension Executor.Job.Band {

    var lower: Self? { Self(rawValue: rawValue &- 1) }

    var higher: Self? { Self(rawValue: rawValue &+ 1) }
}
