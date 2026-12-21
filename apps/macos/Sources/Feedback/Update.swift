extension Composer {
    var hasDraft: Bool {
        report != nil || draft.title?.value != nil || !draft.message.isEmpty || !draft.files.isEmpty || draft.app != nil
    }

    var canRestartForUpdate: Bool {
        !busy && !capture.active && !needsSave && (!hasDraft || library != nil)
    }
}
