import SwiftUI
import UFB

/// What the feedback window needs to add to a report that was already sent.
struct Replying {
    /// Holds the reply apart from the person’s own drafts.
    let composer: Composer
    let store: DraftStore
    let leftOut: LeftOutStore
}

/// The reply at the end of an open report. The report itself stays as it was sent.
struct ReplyMessage: View {
    @ObservedObject var model: Composer
    @State private var annotating: Evidence?
    @State private var inspection: Evidence?
    @State private var recording: Evidence?
    @State private var appOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider()
            if let reviewed = model.report {
                let draft = reviewed.draft
                MessageReading(message: draft.message, files: draft.files, comments: draft.commentCounts, open: { opener($0) }) { _ in EmptyView() }
                    .font(.title3)
                shelves(draft, editable: false)
            } else {
                MessageBlocks(draft: $model.draft, comments: model.draft.commentCounts, prompt: "Reply", open: { opener($0) }) { after, _ in
                    MessageEditor(model: model, after: after, minimumHeight: model.draft.document.blocks.isEmpty ? 66 : 0)
                } actions: { file in
                    FileActions(draft: $model.draft, file: file, cursor: model.cursor,
                                annotate: { annotating = file }, remove: { model.remove(file) })
                }
                .font(.title3)
                shelves(model.draft, editable: true)
            }
        }
        .disabled(model.busy || model.capture.active)
        .sheet(item: $annotating) { file in
            MediaCommentEditor(target: file, notes: model.draft.notes) { notes in
                guard model.report == nil, !model.busy, model.draft.files.contains(where: { $0.id == file.id }) else {
                    throw Problem("Draft changed. Reopen the attachment.")
                }
                model.draft.notes = notes
            }
        }
        .sheet(item: $inspection) { AttachmentInspection(file: $0) }
        .sheet(item: $recording) { RecordingPreview(file: $0) }
    }

    @ViewBuilder private func shelves(_ draft: Draft, editable: Bool) -> some View {
        AttachmentShelves(files: draft.files, placed: draft.document, comments: draft.commentCounts, open: { opener($0) },
                          remove: editable ? { model.remove($0) } : nil, actions: { file in
            if editable {
                FileActions(draft: $model.draft, file: file, cursor: model.cursor,
                            annotate: { annotating = file }, remove: { model.remove(file) })
            }
        }, detail: { _ in EmptyView() })
        if let app = draft.app {
            Shelf(title: "App details", count: 1, open: $appOpen) {
                Text(verbatim: app.text).font(.callout).textSelection(.enabled)
            }
            .overlay(alignment: .topTrailing) {
                if editable { RemoveButton(name: "app details") { model.draft.app = nil } }
            }
        }
    }

    private func opener(_ file: Evidence) -> (() -> Void)? {
        { if file.isRecording { recording = file } else { inspection = file } }
    }
}

/// Everything the reply can have, and Send.
struct ReplyControls: View {
    @ObservedObject var model: Composer
    let leftOut: LeftOut?
    let connection: Connection
    let clearUnsent: () -> Void

    private var screenshot: Evidence? {
        leftOut?.screenshot.flatMap { file in model.draft.files.contains { $0.id == file.id } ? nil : file }
    }
    private var app: SelectedApp? { model.draft.app == nil ? leftOut?.app : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.capture.active { CaptureControls(model: model) { _ in } }
            HStack(spacing: 2) {
                if model.report == nil {
                    HStack(spacing: 2) {
                        Button("Add Files…", systemImage: "paperclip") { model.choose() }
                            .keyboardShortcut("a", modifiers: [.command, .shift])
                            .help("Add Files… (⇧⌘A)")
                        CaptureMenu(model: model)
                        if leftOut?.isEmpty == false { addMenu }
                    }
                    .labelStyle(.iconOnly).buttonStyle(.accessoryBar).controlSize(.large)
                    .padding(.horizontal, 4).frame(height: 32).controlGlass()
                    .disabled(model.capture.active)
                } else if !model.busy {
                    Button("Edit as New Reply") { model.edit() }.controlSize(.large)
                        .help("The first copy may have arrived. A changed reply counts as another one.")
                }
                ZStack(alignment: .trailing) {
                    Color.clear.frame(height: 0) // Keeps Send at the edge when there is no problem to show.
                    if let problem = model.draftError ?? (model.busy || model.sent || model.status.isEmpty ? nil : model.status) {
                        Label { Text(verbatim: problem).fixedSize(horizontal: false, vertical: true) } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                        }
                        .font(.callout).help(model.statusDetail ?? "")
                    }
                }
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 10)
                SendControl(model: model, save: nil) { send() } options: {}
            }
        }
        .disabled(model.busy)
        .alert("Send checks", isPresented: Binding(
            get: { model.sendChecks != nil }, set: { if !$0 { model.sendChecks = nil } }
        ), presenting: model.sendChecks) { checks in
            Button("Send Anyway") { send(confirmed: checks) }
            Button("Cancel", role: .cancel) {}
        } message: { checks in Text(checks.message) }
    }

    private var addMenu: some View {
        Menu {
            if let screenshot {
                Button("Screenshot") {
                    do {
                        try model.draft.addCaptured([screenshot])
                        model.status = ""
                    } catch { model.status = error.localizedDescription }
                }
            }
            if let app { Button(app.text) { model.draft.app = app } }
            Divider()
            Button("Clear Unsent", action: clearUnsent)
        } label: {
            Label("Add", systemImage: "plus")
        }
        .menuStyle(.button).menuIndicator(.hidden)
        .help("Add")
        .fixedSize()
    }

    private func send(confirmed: LocalSendChecks? = nil) {
        Task { await model.sendDraft(connection: connection, confirmed: confirmed) {} }
    }
}
