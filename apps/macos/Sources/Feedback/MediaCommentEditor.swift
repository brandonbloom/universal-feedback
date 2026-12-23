import SwiftUI
import ImageIO

struct MediaCommentEditor<File: DraftFile>: View {
    @Environment(\.dismiss) private var dismiss
    let target: File
    let original: [FileNote]
    let apply: ([FileNote]) throws -> Void
    @State private var notes: [FileNote]
    @State private var editing: UUID?
    @State private var text = ""
    @State private var point: CGPoint?
    @State private var start = ""
    @State private var end = ""
    @State private var error: String?
    @State private var preview: CGImage?
    #if os(macOS)
    @FocusState private var writing: Bool
    #endif

    /// - Parameter notes: Every comment in the draft, including those on other files.
    init(target: File, notes: [FileNote], apply: @escaping ([FileNote]) throws -> Void) {
        self.target = target
        original = notes
        self.apply = apply
        _notes = State(initialValue: notes)
    }

    private var image: Bool { target.info.mediaType.hasPrefix("image/") }
    private var pending: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var unfinished: Bool { !pending && (point != nil || !start.isEmpty || !end.isEmpty) }

    var body: some View {
        #if os(macOS)
        desk.interactiveDismissDisabled().onAppear(perform: load)
        #else
        form.interactiveDismissDisabled().onAppear(perform: load)
        #endif
    }

    private func finish() {
        if pending && !append() { return }
        do {
            if notes != original { try apply(notes) }
            dismiss()
        }
        catch { self.error = error.localizedDescription }
    }

    private func edit(_ note: FileNote) {
        editing = note.id
        text = note.comment
        point = note.x.flatMap { x in note.y.map { CGPoint(x: x, y: $0) } }
        start = note.startMS.map { String(Double($0) / 1000) } ?? ""
        end = note.endMS.map { String(Double($0) / 1000) } ?? ""
    }

    private func load() {
        if image, let source = CGImageSourceCreateWithData(target.bytes as CFData, nil) {
            preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1200
            ] as CFDictionary)
        }
    }

    #if !os(macOS)
    private var form: some View {
        VStack(spacing: 12) {
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Text("Annotations").font(.headline)
                Spacer()
                Button("Done", action: finish).disabled(unfinished || editing != nil && !pending)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: target.info.name).foregroundStyle(.secondary)
                    if let preview {
                        Image(preview, scale: 1, label: Text(verbatim: target.info.name))
                            .resizable().scaledToFit().frame(maxHeight: 260)
                            .overlay {
                                GeometryReader { proxy in
                                    ZStack {
                                        Color.clear.contentShape(Rectangle())
                                            .onTapGesture { location in
                                                point = CGPoint(x: location.x / proxy.size.width, y: location.y / proxy.size.height)
                                            }
                                        if let point {
                                            Circle().fill(Color.accentColor).frame(width: 15, height: 15)
                                                .overlay(Circle().stroke(.white, lineWidth: 2))
                                                .position(x: point.x * proxy.size.width, y: point.y * proxy.size.height)
                                                .allowsHitTesting(false)
                                        }
                                    }
                                }
                            }
                        if point != nil { Button("Clear point") { point = nil } }
                    }
                    if !image {
                        HStack {
                            TextField("Start (seconds)", text: $start)
                            TextField("End (optional)", text: $end)
                        }
                    }
                    TextField("Comment", text: $text, axis: .vertical).lineLimit(2...6)
                    Button(editing == nil ? "Add comment" : "Update comment", systemImage: editing == nil ? "plus" : "checkmark") { _ = append() }
                        .disabled(!pending)
                    ForEach(notes.filter { $0.file == target.id }) { note in
                        Divider()
                        HStack {
                            VStack(alignment: .leading) {
                                if let ms = note.startMS {
                                    Text("\(ms) ms" + (note.endMS.map { " – \($0) ms" } ?? "")).font(.caption)
                                }
                                if let x = note.x, let y = note.y {
                                    Text("\(x.formatted(.percent)), \(y.formatted(.percent))").font(.caption)
                                }
                                Text(verbatim: note.comment)
                            }
                            Spacer()
                            Button("Edit", systemImage: "pencil") { edit(note) }.labelStyle(.iconOnly).disabled(pending || unfinished || editing != nil)
                            Button("Remove", systemImage: "trash", role: .destructive) {
                                notes.removeAll { $0.id == note.id }
                            }.labelStyle(.iconOnly).disabled(editing == note.id)
                        }
                    }
                }.textFieldStyle(.roundedBorder)
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .padding()
    }
    #endif

    private func append() -> Bool {
        func milliseconds(_ value: String) -> Int? {
            guard let seconds = Double(value), seconds >= 0, seconds < 9e12 else { return nil }
            return Int((seconds * 1000).rounded())
        }
        let first = milliseconds(start)
        let last = milliseconds(end)
        guard start.isEmpty || first != nil,
              end.isEmpty || (first != nil && (last ?? -1) > (first ?? -1)) else {
            error = "Use seconds. The end must follow the start."
            return false
        }
        guard text.unicodeScalars.count <= 4096, editing != nil || notes.count < 256 else {
            error = "Use up to 256 comments of 4,096 characters each."
            return false
        }
        let note = FileNote(file: target.id, comment: text, x: point.map { Double($0.x) },
                            y: point.map { Double($0.y) }, startMS: first, endMS: last)
        if let editing, let index = notes.firstIndex(where: { $0.id == editing }) {
            notes[index] = note
        } else { notes.append(note) }
        editing = nil
        start = ""
        end = ""
        text = ""
        point = nil
        error = nil
        return true
    }
}

#if os(macOS)
/// The picture and its comments, side by side. A number ties each comment to its place.
extension MediaCommentEditor {
    private var comments: [FileNote] { notes.filter { $0.file == target.id } }
    private var number: Int {
        (editing.flatMap { id in comments.firstIndex { $0.id == id } } ?? comments.count) + 1
    }

    private var desk: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if let preview { picture(preview) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: target.info.name).font(.headline).lineLimit(1).truncationMode(.middle)
                        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 10)
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(comments.enumerated()), id: \.element.id) { index, note in
                                CommentRow(number: index + 1, note: note, selected: editing == note.id) {
                                    choose(note)
                                } remove: {
                                    notes.removeAll { $0.id == note.id }
                                    if editing == note.id { clear() }
                                }
                            }
                        }.padding(.horizontal, 8)
                    }
                    Divider()
                    entry.padding(16)
                }
                .frame(width: image ? 280 : nil)
            }
            Divider()
            HStack(spacing: 10) {
                if let error {
                    Label { Text(error) } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }.font(.callout)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Done", action: finish).keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(unfinished || editing != nil && !pending)
            }.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .frame(width: image ? 800 : 440, height: image ? 540 : 420)
        .onAppear { writing = true }
    }

    private func picture(_ preview: CGImage) -> some View {
        Image(preview, scale: 1, label: Text(verbatim: target.info.name))
            .resizable().scaledToFit()
            .overlay {
                GeometryReader { proxy in
                    ZStack {
                        Color.clear.contentShape(Rectangle()).onTapGesture { location in
                            point = CGPoint(x: location.x / proxy.size.width, y: location.y / proxy.size.height)
                            writing = true
                        }
                        ForEach(Array(comments.enumerated()), id: \.element.id) { index, note in
                            if editing != note.id, let x = note.x, let y = note.y {
                                Button { choose(note) } label: { CommentPin(number: index + 1, lit: false) }
                                    .buttonStyle(.plain).help(Text(verbatim: note.comment))
                                    .position(x: x * proxy.size.width, y: y * proxy.size.height)
                            }
                        }
                        if let point {
                            CommentPin(number: number, lit: true).allowsHitTesting(false)
                                .position(x: point.x * proxy.size.width, y: point.y * proxy.size.height)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .underPageBackgroundColor).opacity(0.5))
            .overlay(alignment: .trailing) { Divider() }
    }

    private var entry: some View {
        VStack(alignment: .leading, spacing: 8) {
            if image {
                HStack(spacing: 6) {
                    if point == nil {
                        Text("Click the picture to point at something.")
                    } else {
                        CommentPin(number: number, lit: true)
                        Text("On the picture")
                        Button("Remove the point", systemImage: "xmark") { point = nil }
                            .labelStyle(.iconOnly).buttonStyle(QuietIconStyle(size: 20))
                    }
                }.font(.callout).foregroundStyle(.secondary).frame(height: 22)
            } else {
                HStack {
                    TextField("Start (seconds)", text: $start)
                    TextField("End (optional)", text: $end)
                }
            }
            TextField("Comment", text: $text, axis: .vertical).lineLimit(3, reservesSpace: true)
                .focused($writing)
                .onSubmit { if pending { _ = append(); writing = true } }
            HStack {
                Spacer()
                if editing != nil { Button("Stop Editing") { clear() } }
                Button(editing == nil ? "Add" : "Update") { _ = append(); writing = true }.disabled(!pending)
            }
        }.textFieldStyle(.roundedBorder)
    }

    /// Changing to another comment keeps the one being written.
    private func choose(_ note: FileNote) {
        guard editing != note.id, !pending || append() else { return }
        edit(note)
        writing = true
    }

    private func clear() {
        editing = nil
        text = ""
        point = nil
        start = ""
        end = ""
        error = nil
    }
}

private struct CommentPin: View {
    let number: Int
    let lit: Bool

    var body: some View {
        Text(verbatim: "\(number)").font(.system(size: 11, weight: .bold)).monospacedDigit()
            .foregroundStyle(.white).frame(width: 20, height: 20)
            .background(lit ? Color.accentColor : Color(white: 0.25), in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: 1.5))
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .contentShape(Circle())
    }
}

private struct CommentRow: View {
    let number: Int
    let note: FileNote
    let selected: Bool
    let choose: () -> Void
    let remove: () -> Void
    @State private var hovering = false

    private var time: String? {
        note.startMS.map { start in
            func seconds(_ ms: Int) -> String {
                Duration.milliseconds(ms).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: ms % 1000 == 0 ? 0 : 1)))
            }
            return seconds(start) + (note.endMS.map { "–" + seconds($0) } ?? "")
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button(action: choose) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "\(number)").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        .frame(minWidth: 14)
                    VStack(alignment: .leading, spacing: 2) {
                        if let time { Text(verbatim: time).font(.caption).foregroundStyle(.secondary) }
                        Text(verbatim: note.comment).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Edit this comment")
            Button("Remove", systemImage: "trash", action: remove)
                .labelStyle(.iconOnly).buttonStyle(QuietIconStyle(size: 20))
                .help("Remove this comment")
                .opacity(hovering || selected ? 1 : 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(.primary.opacity(selected ? 0.1 : hovering ? 0.05 : 0),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onHover { hovering = $0 }
    }
}
#endif
