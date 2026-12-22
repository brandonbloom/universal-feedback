import Foundation
import UFB

// This example embeds feedback in a command-line task list.
print("☐ Water the plants")
print("Mark complete? [y/N]")
let completed = readLine()?.lowercased() == "y"
print("Feedback [Can I repeat this task every week?]")
let note = readLine() ?? ""
print("Include task status? [y/N]")
var files: [String: Data] = [:]
if readLine()?.lowercased() == "y" {
    files["attachments/status.txt"] = Data("completed=\(completed)\n".utf8)
}
let report = try Report(
    message: note.isEmpty ? "Can I repeat this task every week?" : note,
    fields: ["app": "Little List", "version": "1.0"], files: files)
let destination = URL(fileURLWithPath: "little-list-\(report.id.uuidString.lowercased()).ufb")
try report.archive().write(to: destination, options: .withoutOverwriting)
print("Saved \(destination.lastPathComponent)")
