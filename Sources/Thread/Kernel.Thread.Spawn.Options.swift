import Kernel_Thread

extension Kernel.Thread.Spawn.Options {

    func named(_ fallback: Swift.String) -> Self {
        guard name == nil else { return self }
        var named = self
        named.name = fallback
        return named
    }
}
