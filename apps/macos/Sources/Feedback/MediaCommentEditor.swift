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
        VStack(spacing: 12) {
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Text("Annotations").font(.headline)
                Spacer()
                Button("Done") {
                    if pending && !append() { return }
                    do {
                        if notes != original { try apply(notes) }
                        dismiss()
                    }
                    catch { self.error = error.localizedDescription }
                }.disabled(unfinished || editing != nil && !pending)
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
                            Button("Edit", systemImage: "pencil") {
                                editing = note.id
                                text = note.comment
                                if let x = note.x, let y = note.y { point = CGPoint(x: x, y: y) }
                                start = note.startMS.map { String(Double($0) / 1000) } ?? ""
                                end = note.endMS.map { String(Double($0) / 1000) } ?? ""
                            }.labelStyle(.iconOnly).disabled(pending || unfinished || editing != nil)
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
        #if os(macOS)
        .frame(width: 490, height: 580)
        #endif
        .interactiveDismissDisabled()
        .onAppear {
            if image, let source = CGImageSourceCreateWithData(target.bytes as CFData, nil) {
                preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1200
                ] as CFDictionary)
            }
        }
    }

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
