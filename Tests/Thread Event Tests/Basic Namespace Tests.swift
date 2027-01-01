#if Event && Completion
    import Buffer
    import Thread_Event
    import Thread_Completion
    import Kernel
    import Memory
    import Synchronization
    import Standard_Library_Extensions_Test_Support
    import Testing
    import Thread

    enum `Basic Tests` {}

    extension `Basic Tests` {
        @Suite(.hang)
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
