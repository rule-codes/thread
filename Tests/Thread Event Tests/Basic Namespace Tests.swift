#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Memory
    import Synchronization
    import Testing
    import Thread

    enum `Basic Tests` {}

    extension `Basic Tests` {
        @Suite(.timeLimit(.minutes(1)))
        struct `Test` {
            @Suite struct `Unit` {}
            @Suite struct `Edge Case` {}
            @Suite struct `Integration` {}
            @Suite(.serialized) struct `Performance` {}
        }
    }

    extension `Basic Tests`.`Test`.Unit {
        @Test
        func `Basic namespace exists`() {

        }
    }
#endif
