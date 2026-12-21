extension Composer {
    var canRestartForUpdate: Bool {
        !busy && report == nil && draft.title?.value == nil && draft.message.isEmpty && draft.files.isEmpty && draft.app == nil
    }
}
