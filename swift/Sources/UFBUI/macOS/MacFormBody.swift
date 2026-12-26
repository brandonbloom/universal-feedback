#if os(macOS)
import SwiftUI

extension FormModel: DraftHost {
    var keptSecrets: Set<String> {
        get { draft.secrecy?.kept ?? [] }
        set {
            var secrecy = draft.secrecy ?? Secrecy()
            secrecy.kept = newValue
            draft.secrecy = secrecy
        }
    }
    var takesChanges: Bool { !busy }

    func original(at location: Int, after id: UUID?) -> String? { draft.original(at: location, after: id) }
    func noteRemoval(of value: String, at location: Int, after id: UUID?) { draft.noteRemoval(of: value, at: location, after: id) }
    func remove(_ file: Attachment) { draft.remove(file) }

    func pasteImage(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard !busy, let data = board.data(forType: type) else { return false }
        return stage { try $0.attachImage(data, name: "Pasted image \($0.files.count + 1)") }
    }

    @discardableResult func attach(_ urls: [URL]) -> Bool {
        guard !busy, !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
        return stage { draft in for url in urls { try draft.attach(contentsOf: url) } }
    }

    /// Adds everything or nothing.
    private func stage(_ change: (inout FormDraft) throws -> Void) -> Bool {
        var staged = draft
        do { try change(&staged) } catch {
            problem = error is FileLimit ? error.localizedDescription : "Couldn’t read the selection."
            return false
        }
        add(Array(staged.files.dropFirst(draft.files.count)))
        return true
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK { attach(panel.urls) }
    }

    func saveCopy() async {
        guard let copy = await copy() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = FeedbackTitle.bundleFilename(copy.title, id: draft.id)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try copy.bundle.write(to: url, options: .atomic) } catch { problem = "Couldn’t save a copy. Choose another location." }
    }
}

/// The form on the Mac.
struct FormBody: View {
    @ObservedObject var model: FormModel
    let close: () -> Void
    @State private var opened = OpenFiles<Attachment>()
    @State private var space: CGFloat = 0
    @State private var showingFrom = false
    @State private var showingPrivacy = false
    @State private var deleting = false

    private var showsFrom: Bool { showingFrom || model.draft.from != nil }
    private var addsScreenshot: Bool { model.screenshot != nil && model.dismissedScreenshot }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            FormFields(model: model, showsFrom: showsFrom)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    FormNotice(model: model)
                    DraftMessage(model: model, opened: $opened, minimumHeight: 80, fills: true)
                    SuggestedScreenshot(model: model) { opened.open($0) }
                }
                .padding(DraftLayout.margin)
                .frame(minHeight: space, alignment: .top)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { space = $0 }
            .overlay { if model.receivingFiles { DropHint() } }
            footer.padding(.horizontal, DraftLayout.margin).padding(.vertical, 12)
        }
        .frame(minWidth: 480, idealWidth: 560, minHeight: 380, idealHeight: 480)
        .background(Color(nsColor: .textBackgroundColor))
        .disabled(model.busy)
        .openFiles($opened, in: model)
        .sheet(isPresented: Binding { model.questions != nil } set: { if !$0 { model.questions = nil } }) {
            SendQuestionPanel("Send to \(FormModel.appName)?", place: FormModel.appName, action: "Send",
                              questions: model.questions ?? [], remembers: false,
                              addScreenshot: model.screenshot == nil ? nil : {
                                  // Adding returns to the draft, so the person sees the picture before it goes anywhere.
                                  model.questions = nil
                                  model.addScreenshot()
                              }, back: { model.questions = nil }) { answers in Task { await model.submit(answers) } }
                .padding(20).frame(width: 440)
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("Feedback").font(.headline).accessibilityAddTraits(.isHeader)
            Spacer()
            Group {
                Button("Delete Draft", systemImage: "trash") { deleting = true }.help("Delete Draft").disabled(model.draft.isBlank)
                    .confirmationDialog("Delete this draft?", isPresented: $deleting) {
                        Button("Delete Draft", role: .destructive) {
                            Task {
                                await model.delete()
                                close()
                            }
                        }
                    }
                Button("Close", systemImage: "xmark", action: close).help("Close (esc)").keyboardShortcut(.cancelAction)
            }.quietIcon()
        }
        .padding(.leading, DraftLayout.margin).padding(.trailing, 12).frame(height: 42)
    }

    private var footer: some View {
        HStack(spacing: 2) {
            HStack(spacing: 2) {
                Button("Add Files…", systemImage: "paperclip", action: model.chooseFiles)
                    .keyboardShortcut("a", modifiers: [.command, .shift]).help("Add Files… (⇧⌘A)")
                if !model.draft.details.isEmpty {
                    Button("Privacy Controls", systemImage: "hand.raised") { showingPrivacy.toggle() }.help("Privacy Controls")
                        .popover(isPresented: $showingPrivacy) {
                            Form { DetailRows(model: model) }.formStyle(.grouped).frame(width: 300).fixedSize()
                        }
                }
                if !showsFrom || addsScreenshot { addMenu }
            }
            .labelStyle(.iconOnly).buttonStyle(.accessoryBar).controlSize(.large)
            .padding(.horizontal, 4).frame(height: 32).controlGlass()
            // Why it stopped sits with the button.
            VStack(alignment: .trailing) { if let problem = model.problem { ProblemLabel(text: problem) } }
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 10)
            if model.saves {
                SendControl(.save, isReady: model.isReady) { Task { await model.saveCopy() } } options: {}
            } else {
                SendControl(model.busy ? .sending : model.draft.tried ? .retry : .send, isReady: model.isReady) {
                    Task { await model.submit() }
                } options: {
                    Button("Save a Copy…") { Task { await model.saveCopy() } }.disabled(!model.canSaveCopy)
                }
            }
        }
    }

    private var addMenu: some View {
        Menu {
            if addsScreenshot { Button("Screenshot", action: model.addScreenshot) }
            if !showsFrom { Button("From") { showingFrom = true } }
        } label: { Label("Add", systemImage: "plus") }
        .menuStyle(.button).menuIndicator(.hidden).help("Add").fixedSize()
    }
}
#endif
