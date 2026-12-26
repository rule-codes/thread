#if os(Windows)
    import Microsoft_Windows_32_Message

    extension Thread.Executor.Wait.Message {

        enum Pump {
            case emptied
            case more
            case quit(Int32)
        }
    }
#endif
