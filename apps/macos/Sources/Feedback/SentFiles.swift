import SwiftUI
@_spi(Apps) import UFBUI

/// The files of one sent message, as they left this Mac.
struct SentFiles: Sendable {
    let files: [Evidence]
    let comments: [UUID: Int]
}

/// Keeps a copy of what was sent, so an open report can show its pictures.
actor SentStore {
    private let store: DraftStore

    init(directory: URL) { store = DraftStore(directory: directory) }

    /// Each message has its own ID: the report’s, or the reply’s.
    func keep(_ sent: Draft, for message: UUID) throws {
        guard !sent.files.isEmpty else { return }
        var copy = Draft()
        copy.append(sent.files)
        copy.notes = sent.notes
        try store.save(copy, id: message, port: "")
    }

    func files(for messages: [UUID]) -> [UUID: SentFiles] {
        var found: [UUID: SentFiles] = [:]
        for id in messages {
            guard let draft = try? store.load(id).draft else { continue }
            found[id] = SentFiles(files: draft.files, comments: draft.commentCounts)
        }
        return found
    }

    func prune(keeping messages: Set<UUID>) throws {
        for entry in try store.entries() where !messages.contains(entry.id) { try store.delete(entry.id) }
    }
}

/// A sent message with its pictures and files in place.
struct SentMessage: View {
    let message: String
    /// The files’ names, for when there is no copy of them on this Mac.
    let names: [String]
    let sent: SentFiles?
    @State private var inspection: Evidence?
    @State private var recording: Evidence?

    var body: some View {
        if let sent {
            let placed = MessageDocument(message) { id in sent.files.contains { $0.id == id } }
            let rest = sent.files.filter { !placed.contains($0.id) }
            let media = rest.filter(\.isMedia)
            VStack(alignment: .leading, spacing: 12) {
                if !message.isEmpty {
                    MessageReading(message: message, files: sent.files, comments: sent.comments, open: { opener($0) }) { _ in EmptyView() }
                        .font(.title3)
                }
                if media.count == 1 {
                    PlacedMedia(file: media[0], comments: sent.comments[media[0].id] ?? 0, open: opener(media[0])) { EmptyView() }
                } else if !media.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .top)],
                              alignment: .leading, spacing: 12) {
                        ForEach(media) { file in
                            GalleryMedia(file: file, comments: sent.comments[file.id] ?? 0, open: opener(file), remove: nil) { EmptyView() }
                        }
                    }
                }
                ForEach(rest.filter { !$0.isMedia }) { file in
                    FileRow(file: file, open: opener(file), remove: nil) { EmptyView() }
                }
            }
            .sheet(item: $inspection) { AttachmentInspection(file: $0) }
            .sheet(item: $recording) { RecordingPreview(file: $0) }
        } else {
            Text(verbatim: message.isEmpty ? "Files only" : MessageDocument.summary(message)).font(.title3)
            ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                Label { Text(verbatim: name).lineLimit(1).truncationMode(.middle) } icon: {
                    Image(systemName: "paperclip").foregroundStyle(.secondary)
                }.font(.callout)
            }
        }
    }

    private func opener(_ file: Evidence) -> (() -> Void)? {
        { if file.isRecording { recording = file } else { inspection = file } }
    }
}
