import Stack_Atomic

extension Thread.Executor.Timed {

    // SAFETY: a node is written once before its push and read once after its take; the stack's release and acquire order the two.
    @safe struct Link: @unchecked Sendable {
        let node: Unmanaged<Node>

        init(_ node: Node) {
            unsafe self.node = Unmanaged.passRetained(node)
        }
    }
}

extension Thread.Executor.Timed.Link {

    func take() -> Thread.Executor.Timed.Node {
        unsafe node.takeRetainedValue()
    }
}

extension Thread.Executor.Timed.Link: __StackAtomicLinkProtocol {

    init(word: Thread.Executor.Timed.Inbox.Word) {
        guard let pointer = unsafe UnsafeRawPointer(bitPattern: word.bits) else {
            preconditionFailure("a timed node's word is its address")
        }
        unsafe self.node = Unmanaged<Thread.Executor.Timed.Node>.fromOpaque(pointer)
    }

    var word: Thread.Executor.Timed.Inbox.Word {
        guard let word = Thread.Executor.Timed.Inbox.Word(UInt(bitPattern: unsafe node.toOpaque())) else {
            preconditionFailure("a timed node's word is its aligned address")
        }
        return word
    }

    var link: UInt {
        get { unsafe node._withUnsafeGuaranteedRef { $0.link } }
        nonmutating set { unsafe node._withUnsafeGuaranteedRef { $0.link = newValue } }
    }
}

extension Thread.Executor.Timed {

    typealias Inbox = __StackAtomic<Link>
}
