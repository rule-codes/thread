import Stack_Atomic
import Synchronization

extension Thread.Executor.Timed {

    // SAFETY: a link holds one retain of its node, made in init(_:) and given up in take(); the stack hands each link out once.
    @safe struct Link: Sendable {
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
        get { unsafe node._withUnsafeGuaranteedRef { $0.link.load(ordering: .relaxed) } }
        nonmutating set { unsafe node._withUnsafeGuaranteedRef { $0.link.store(newValue, ordering: .relaxed) } }
    }
}

extension Thread.Executor.Timed {

    typealias Inbox = __StackAtomic<Link>
}
