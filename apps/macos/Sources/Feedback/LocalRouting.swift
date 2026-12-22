import Foundation
import UFB

extension Composer {
    var presetPort: String? { approval?.endpoint.port.map(String.init) ?? launchPort }
    var receiver: URL? { destination ?? (email == nil ? LocalTransport.endpoint(port: port) : nil) }
    var presetName: String { approval == nil ? "Local feedback" : "Codex on this Mac" }
    var receiverName: String {
        if approvesMessage { return "Codex on this Mac" }
        if let presetPort, receiver == LocalTransport.endpoint(port: presetPort) { return "Local feedback" }
        return "Custom local receiver"
    }

    func configureReceiver(port: String, approval: Approval?) {
        guard LocalTransport.endpoint(port: port) != nil else { return }
        launchPort = port
        self.approval = approval
        if !hasDraft { self.port = port }
    }

    func useCustomPort(_ value: String) {
        guard destination == nil, !busy, LocalTransport.endpoint(port: value) != nil else { return }
        email = nil
        port = value
    }

    func usePreset() {
        guard destination == nil, !busy, let presetPort else { return }
        email = nil
        port = presetPort
    }
}

// Bind Send Anyway to the reviewed report and receiver. A stale alert must
// not authorize a different submission or silently redirect a retry.
struct LocalSendChecks: Equatable {
    let id: UUID
    let endpoint: URL
    let missing: MissingAttachment?
    let screenshotID: UUID?
    // Set when the message mentions a screenshot and the suggested one is still undecided.
    var offersScreenshot: Bool { screenshotID != nil }
    let message: String

    init?(report: Report, endpoint: URL, name: String, draftID: UUID, screenshotID: UUID?,
          checkEvidence: Bool) throws {
        let manifest = report.manifest
        let attachments = SendChecks(message: manifest.message ?? "",
                                     mediaTypes: manifest.artifacts.map(\.mediaType))
        var warnings = [String]()
        if let attachments { warnings.append(attachments.message) }
        let offered = [.screenshot, .both].contains(attachments?.missing) ? screenshotID : nil
        if offered != nil {
            warnings.append("You can add the suggested screenshot and check it for private details, or send without it.")
        }
        if checkEvidence {
            let parts = Dictionary(uniqueKeysWithValues: report.files.map { ($0.id, $0.bytes) })
            let checks = try manifest.review(parts: parts)
            if !report.files.isEmpty {
                warnings.append("This receiver will get all attached files, including their names and metadata.")
            }
            if manifest.app != nil { warnings.append("The selected app details will also be shared.") }
            if checks.contains(where: { !$0.flags.isEmpty }) {
                warnings.append("The report may contain a private address or credential.")
            }
            if checks.contains(where: { $0.status != "screened" }) {
                warnings.append("Some file contents couldn’t be checked on this Mac.")
            }
        }
        guard !warnings.isEmpty else { return nil }
        id = draftID
        self.endpoint = endpoint
        missing = attachments?.missing
        self.screenshotID = offered
        message = (["Send to \(name) at \(endpoint.absoluteString)?"] + warnings).joined(separator: "\n\n")
    }
}
