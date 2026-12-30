package import Kernel_Completion

extension Thread.Executor.Completion {

    package struct Source: ~Copyable {
        package let kernel: Kernel.Completion

        init(kernel: consuming Kernel.Completion) {
            self.kernel = kernel
        }

        deinit {
            kernel.close()
        }
    }
}
