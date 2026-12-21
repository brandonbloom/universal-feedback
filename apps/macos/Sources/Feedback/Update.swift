extension Composer {
    var canRestartForUpdate: Bool {
        !busy && report == nil && draft.message.isEmpty && draft.files.isEmpty && draft.app == nil
    }
}
