import Foundation
import UFB

// This example embeds feedback in a command-line task list.
print("☐ Water the plants")
print("Mark complete? [y/N]")
let completed = readLine()?.lowercased() == "y"
print("Feedback [Can I repeat this task every week?]")
let note = readLine() ?? ""
print("Include task status? [y/N]")
var files: [Artifact] = []
var parts: [UUID: Data] = [:]
if readLine()?.lowercased() == "y" {
    let data = Data("completed=\(completed)\n".utf8)
    let status = Artifact(name: "status.txt", mediaType: "text/plain", data: data)
    files.append(status)
    parts[status.id] = data
}
let report = try Manifest(
    message: note.isEmpty ? "Can I repeat this task every week?" : note,
    app: "Little List", reportingApp: "Little List", reportingAppVersion: "1.0",
    artifacts: files)
let destination = URL(fileURLWithPath: "little-list-\(report.id).ufb")
try report.archive(parts: parts).write(to: destination, options: .withoutOverwriting)
print("Saved \(destination.lastPathComponent)")
