import SwiftUI
import UFB
import ImageIO

protocol CommentFile: Identifiable where ID == UUID {
    var info: Artifact { get }
    var bytes: Data { get }
    init(info: Artifact, bytes: Data)
}

extension Array where Element: CommentFile {
    // Only rewrite a single, fully understood sidecar. Leave imported profiles intact.
    func comments() throws -> [MediaComment] {
        let documents = filter { $0.info.profile == "annotations" }
        guard documents.count <= 1 else { throw FeedbackError.invalid }
        guard let file = documents.first else { return [] }
        return try MediaComment.read(file.bytes)
    }

    func replacingComments(_ comments: [MediaComment], limit: Int) throws -> Self {
        _ = try self.comments()
        var result = filter { $0.info.profile != "annotations" }
        guard !comments.isEmpty else { return result }
        let output = try MediaComment.attachment(comments, for: result.map(\.info))
        guard result.count < 16, result.reduce(output.data.count, { $0 + $1.bytes.count }) <= limit else {
            throw CommentError.capacity
        }
        result.append(Element(info: output.artifact, bytes: output.data))
        return result
    }

    func removing(_ file: Element, limit: Int) throws -> Self {
        let kept = filter { $0.id != file.id }
        guard file.info.profile != "annotations" else { return kept }
        let before = try comments()
        let after = before.filter { $0.artifactID != file.id }
        guard before.count != after.count else { return kept }
        return try kept.replacingComments(after, limit: limit)
    }
}

private enum CommentError: LocalizedError {
    case capacity
    var errorDescription: String? { "Remove a file to make room for annotations." }
}

struct MediaCommentEditor<File: CommentFile>: View {
    @Environment(\.dismiss) private var dismiss
    let target: File
    let files: [File]
    let apply: ([MediaComment]) throws -> Void
    @State private var notes = [MediaComment]()
    @State private var editing: UUID?
    @State private var text = ""
    @State private var point: CGPoint?
    @State private var start = ""
    @State private var end = ""
    @State private var error: String?
    @State private var readable = false
    @State private var preview: CGImage?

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
                        if try files.comments().map(\.id) != notes.map(\.id) { try apply(notes) }
                        dismiss()
                    }
                    catch { self.error = error.localizedDescription }
                }.disabled(!readable || unfinished || editing != nil && !pending)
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
                        .disabled(!pending || !readable)
                    ForEach(notes.filter { $0.artifactID == target.id }, id: \.id) { note in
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
            do { notes = try files.comments(); readable = true }
            catch { self.error = "This annotation format can’t be edited here." }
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
        let note = MediaComment(artifactID: target.id, comment: text, x: point.map { Double($0.x) },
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
