import Foundation
@_spi(Apps) import UFBUI

extension Draft {
    /// Values from everything the person typed.
    var secrets: [String] {
        let document = document
        var texts = [title?.value ?? "", document.opening]
        texts += document.blocks.map(\.text)
        texts.append(from ?? "")
        texts += notes.map(\.comment)
        return Secrets.values(in: texts)
    }
}

extension Composer {
    /// What a mark in the message replaced, if this Mac still knows.
    func original(at location: Int, after id: UUID?) -> String? {
        let index = draft.index(ofMarkAt: location, after: id)
        return removals.originals.indices.contains(index) ? removals.originals[index] : nil
    }

    /// Call this once the mark is in the message.
    func noteRemoval(of value: String, at location: Int, after id: UUID?) {
        removals.note(value, at: draft.index(ofMarkAt: location, after: id))
    }

    /// Takes a value out of everything the person typed.
    func removeSecret(_ value: String) {
        guard !value.isEmpty, !Secrets.mark.contains(value) else { return }
        let places: [UUID?] = [nil] + draft.document.blocks.map(\.id)
        for id in places {
            while true {
                let text = draft.document.text(after: id) as NSString
                let range = text.range(of: value)
                guard range.location != NSNotFound else { break }
                draft.setText(text.replacingCharacters(in: range, with: Secrets.mark), after: id)
                noteRemoval(of: value, at: range.location, after: id)
            }
        }
        if let title = draft.title, title.text.contains(value) {
            draft.title = FeedbackTitle(text: title.text.replacingOccurrences(of: value, with: Secrets.mark))
        }
        if let from = draft.from, from.contains(value) {
            draft.from = from.replacingOccurrences(of: value, with: Secrets.mark)
        }
        if draft.notes.contains(where: { $0.comment.contains(value) }) {
            draft.notes = draft.notes.map { note in
                FileNote(id: note.id, file: note.file, comment: note.comment.replacingOccurrences(of: value, with: Secrets.mark),
                         x: note.x, y: note.y, startMS: note.startMS, endMS: note.endMS)
            }
        }
    }
}
