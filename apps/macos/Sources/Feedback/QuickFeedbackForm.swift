import SwiftUI

struct QuickFeedbackForm: View {
    static let width: CGFloat = 640

    @Environment(\.colorScheme) private var colors
    @ObservedObject var model: Composer
    @Bindable var state: QuickState
    let capture: (ScreenTarget) -> Void
    let allow: (CGRect?) -> Void
    let expand: () -> Void
    let close: () -> Void
    let resize: (CGSize) -> Void
    @State private var allowButton = NSView()
    @State private var preview: Evidence?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let question = model.question { asked(question) }
            HStack(alignment: .top, spacing: 8) {
                ScrollView {
                    MessageBlocks(draft: $model.draft, comments: [:],
                                  prompt: model.question == nil ? "What happened?" : "Your answer", open: { _ in nil }) { after, _ in
                        MessageEditor(model: model, after: after, minimumHeight: model.draft.document.blocks.isEmpty ? 66 : 0)
                    } actions: { file in
                        Button("Remove", systemImage: "trash", role: .destructive) { model.remove(file) }
                    }
                    .font(.title3)
                }
                .frame(height: model.draft.document.blocks.isEmpty ? 68 : 190)
                .disabled(model.report != nil)
                Button("Close and keep the draft", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help("Close and keep the draft")
            }
            files
            from
            notices
            toolbar
        }
        .padding(14)
        .frame(width: Self.width)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.14)) }
        .fixedSize()
        .disabled(model.busy)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { resize($0) }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .id(model.localID)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick Feedback")
    }

    private func asked(_ question: Question) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: "Question about “\(question.title)”").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(verbatim: question.text).font(.callout.weight(.medium)).lineLimit(6).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
    }

    /// Everything the message doesn’t already show.
    @ViewBuilder private var files: some View {
        let placed = model.draft.document
        let files = model.draft.files.filter { !placed.contains($0.id) }
        if !files.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(files) { file in thumbnail(file) }
                }.padding(.top, 6).padding(.trailing, 8)
            }
            .scrollIndicators(.never)
            .disabled(model.report != nil)
        }
    }

    private func thumbnail(_ file: Evidence) -> some View {
        Button { preview = file } label: {
            Group {
                if let image = Thumbnails.image(file) {
                    Image(decorative: image, scale: 1).resizable().scaledToFit().frame(maxWidth: 130)
                } else {
                    VStack(spacing: 3) {
                        Image(systemName: file.isRecording ? "play.rectangle" : "doc").font(.title2)
                        Text(verbatim: file.isRecording ? "Recording" : file.info.name).font(.caption).lineLimit(1).truncationMode(.middle)
                    }
                    .foregroundStyle(.secondary).padding(.horizontal, 8).frame(width: 100)
                }
            }
            .frame(height: 62)
            .frame(minWidth: 44)
            .background(.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.separator) }
        }
        .buttonStyle(.plain)
        .help("Look closer")
        .accessibilityLabel("Preview \(file.info.name)")
        .popover(isPresented: Binding(get: { preview?.id == file.id }, set: { if !$0 { preview = nil } })) {
            closeUp(file)
        }
        .overlay(alignment: .topTrailing) {
            Button { model.remove(file) } label: {
                Label("Remove \(file.info.name)", systemImage: "xmark.circle.fill")
                    .labelStyle(.iconOnly).font(.title3)
                    .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.75))
            }
            .buttonStyle(.plain).offset(x: 7, y: -7).help("Remove")
        }
    }

    // Nothing here may open another window, which would be stuck behind the frozen screen.
    @ViewBuilder private func closeUp(_ file: Evidence) -> some View {
        if file.isRecording {
            RecordingPreview(file: file)
        } else if let image = Thumbnails.image(file) {
            Image(decorative: image, scale: 1).resizable().scaledToFit()
                .frame(maxWidth: 720, maxHeight: 440).padding(8)
        } else {
            Text("Open the full form to look inside \(file.info.name).").padding()
        }
    }

    @ViewBuilder private var notices: some View {
        if state.needsAccess {
            HStack(spacing: 10) {
                Image(systemName: "camera.viewfinder").font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
                Text("To add pictures of your screen, allow Screen Recording. You can write without it.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Allow") { allow(allowButton.screenFrame) }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(.blue)
                    .background { ScreenAnchor(view: allowButton) }
                    .help("Open System Settings to allow Screen Recording")
            }
        }
        if let checks = model.sendChecks {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: checks.message).font(.callout).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(model.email == nil ? "Send Anyway" : "Continue") { send(confirmed: checks) }
                    Button("Cancel") { model.sendChecks = nil }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 9))
        }
        ForEach([state.notice, model.draftError, model.status.isEmpty ? nil : model.status].compactMap { $0 }, id: \.self) { text in
            HStack {
                if model.busy { ProgressView().controlSize(.small) }
                Text(verbatim: text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if model.report != nil, !model.busy, !model.sent { Button("Edit") { model.edit() }.buttonStyle(.link) }
            }
        }
    }

    /// The full form has the choices. This only says what the reader will learn.
    @ViewBuilder private var from: some View {
        if model.email != nil || model.draft.from != nil {
            Button(action: expand) {
                Label { Text(verbatim: "From \(model.sender.text)") } icon: { Image(systemName: model.sender.icon) }
                    .lineLimit(1).truncationMode(.middle)
            }
            .buttonStyle(.plain).font(.callout).foregroundStyle(.secondary)
            .disabled(model.question != nil)
            .help("Change who this is from in the full form")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            if !state.needsAccess, let whole = state.whole {
                Group {
                    if QuickState.canRecord {
                        Picker("Capture", selection: Binding(get: { state.records }, set: { state.video = $0 != state.option })) {
                            Image(systemName: "camera").accessibilityLabel("Picture").tag(false)
                            Image(systemName: "video").accessibilityLabel("Video").tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        .help("Picture or silent video. Hold Option to switch.")
                    }
                    if let front = state.front {
                        Button(front.app ?? "Window") { capture(front) }
                            .help(state.records ? "Record this window" : "Add a picture of this window")
                    }
                    Button("Whole Screen") { capture(whole) }
                        .help(state.records ? "Record the whole screen" : "Add a picture of the whole screen")
                }
                .disabled(model.report != nil || model.capture.active)
            }
            Spacer(minLength: 4)
            if model.question == nil {
                Button(action: expand) {
                    Text(verbatim: model.destinationText.isEmpty ? "Choose where to send" : "To \(model.destinationText)")
                        .lineLimit(1).truncationMode(.middle)
                }
                .buttonStyle(.plain).font(.callout).foregroundStyle(.secondary)
                .help("Change the destination in the full form")
                Button("Open the full form", systemImage: "arrow.up.left.and.arrow.down.right", action: expand)
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help("Open the full form")
            }
            sendButton
        }
        .lineLimit(1)
    }

    private var sendButton: some View {
        Button { send() } label: {
            Label(model.email != nil ? "Open Email" : model.destination == nil ? "Send" : "Retry",
                  systemImage: model.email != nil ? "envelope.fill" : model.destination == nil ? "paperplane.fill" : "arrow.clockwise")
                .fontWeight(.semibold).padding(.horizontal, 14).frame(height: 30)
                .foregroundStyle(colors.feedbackBackground)
                .background(colors.feedbackForeground, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.return, modifiers: .command)
        .help("Send (⌘↩)")
        .disabled(!model.canSend)
    }

    private func send(confirmed: LocalSendChecks? = nil) {
        Task {
            if model.email != nil { await model.openEmail(confirmed: confirmed, dismiss: close) }
            else { await model.sendDraft(confirmed: confirmed, dismiss: close) }
        }
    }
}

extension Composer {
    /// An empty form has nothing to send yet.
    var canSend: Bool {
        hasDraft && !sent && draft.title?.valid != false && !searchingSecurity && !capture.active && !capture.preparing
            && (receiver != nil || email != nil)
    }
}
