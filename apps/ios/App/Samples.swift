import Foundation
import ImageIO
import os
import UFB
@_spi(Apps) import UFBUI

extension Connection {
    /// How the app reaches sites. Samples never reach any.
    static func app(progress: (@Sendable (Int, Int) -> Void)? = nil) -> Connection {
        #if DEBUG
        if Samples.requested { return Samples.connection }
        #endif
        return .direct(progress: progress)
    }

    static var app: Connection { app(progress: nil) }
}

#if DEBUG
/// The whole app with made-up feedback, to try by hand.
///
/// It keeps nothing after it closes and sends nothing. Your own drafts and accounts stay out of it.
///
///     xcrun simctl launch booted com.fulbloom.ufb.prototype -UFBSamples YES
enum Samples {
    static var requested: Bool {
        // A build made for trying things out says so itself.
        UserDefaults.standard.bool(forKey: "UFBSamples") || Bundle.main.object(forInfoDictionaryKey: "UFBSamples") as? Bool == true
    }

    /// One of these, after `-UFBSampleScreen`, opens at launch.
    enum Screen: String { case new, draft, email, github, account, asks, security, unconfirmed, sent, asked, marks, questions }

    static var screen: Report? {
        UserDefaults.standard.string(forKey: "UFBSampleScreen").flatMap(Screen.init).map(report)
    }

    static func report(_ screen: Screen) -> Report { atHome(made(screen)) }

    /// An app with one tracker sends everything there.
    private static func atHome(_ report: Report) -> Report {
        guard let only = Trackers.only, report.tracker == nil else { return report }
        var report = report
        report.destination = only.origin.absoluteString
        if report.delivered {
            report.householdReporter = asked.householdReporter
            report.receipt = Receipt(ref: "#12")
        }
        return report
    }

    private static func made(_ screen: Screen) -> Report {
        switch screen {
        case .new: Report(destination: "https://catalog.example")
        case .draft: story(to: "https://catalog.example", located: true)
        case .email: story(to: "sam@example.org")
        case .github: story(to: "ufb+github://github.com/example/catalog")
        case .account: Report(message: "Can I sort the list by date?", destination: "https://feedback.example")
        case .asks: Report(message: "Can I sort the list by date?", destination: "https://board.example")
        case .security: security
        case .unconfirmed: unconfirmed
        case .sent: sent("Search filters reset on return", "Search loses my filters when I go back to the results.")
        case .asked: asked
        case .marks: marks
        case .questions: questions
        }
    }

    /// A password that is still there, one that is gone, and a photo with a location.
    static var marks: Report {
        var report = story(to: "https://board.example", located: true)
        report.setText("I signed in with password: plum-42-sky, then with password: grape-17-sea, and opened a result.", after: nil)
        report.removeSecret("grape-17-sea")
        return report
    }

    /// Something for Send to ask about.
    static var questions: Report {
        Report(message: "The screenshot shows it. My password: plum-42-sky stopped working.", destination: "https://board.example")
    }

    @MainActor static func library() -> Library {
        let library = Library(folder: URL.temporaryDirectory.appending(path: "Samples-" + UUID().uuidString))
        let hour = 3600.0
        let reports: [(Report, Double)] = [
            (story(to: "sam@example.org", located: true), 0.4),
            (unconfirmed, 26),
            (Report(message: "Can I sort the list by date?", destination: "https://board.example"), 50),
            (asked, 5),
            (sent("Search filters reset on return", "Search loses my filters when I go back to the results."), 2),
            (sent("Checkout button hidden", "The checkout button is under the keyboard on my phone.", to: "support@shop.example"), 28),
            (sent("Empty search page", "Searching for a single letter shows an empty page.", to: "ufb+github://github.com/example/catalog"), 40),
            (sent("Sorting by date", "Sorting by date would help me find new results.", to: "sam@example.org"), 24 * 3),
            (sent("Results scroll position", "The results list scrolls back to the top."), 24 * 5),
        ]
        try? FileManager.default.createDirectory(at: library.folder, withIntermediateDirectories: true)
        for (report, age) in reports {
            var copy = atHome(report)
            copy.modified = Date().addingTimeInterval(-age * hour)
            try? JSONEncoder().encode(copy).write(to: library.folder.appending(path: copy.id.uuidString))
        }
        return library
    }

    /// Made up, like everything here. An app with a tracker of its own shows that one.
    static let tracker = Tracker(name: "Home", address: URL(string: "https://home.example")!)

    static let vault = sampleVault([("https://feedback.example/", "sam@example.org")])

    private static func story(to destination: String, located: Bool = false) -> Report {
        var report = Report(message: "I filtered the list and opened a result.", destination: destination)
        try! report.attach(located ? photo : sampleScreenshot(), name: "Results.png", type: "image/png")
        report.place(report.files[0], at: nil)
        report.setText("Then I went back, and every result was there again.", after: report.files[0].id)
        report.subject = FeedbackTitle(text: "Search filters reset on return", generated: true)
        return report
    }

    /// The tracker has a question about this one.
    static let asked: Report = {
        var report = sent("List stops loading", "The list stops loading after the first page.", to: (Trackers.only ?? tracker).origin.absoluteString)
        report.householdReporter = String(repeating: "a", count: 64)
        return report
    }()

    /// A picture that says where it was taken, as a photo from the camera can.
    static let photo: Data = {
        let bytes = NSMutableData()
        let source = CGImageSourceCreateWithData(sampleScreenshot() as CFData, nil)!
        let photo = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil)!
        let place = [kCGImagePropertyGPSLatitude: 51.4779, kCGImagePropertyGPSLatitudeRef: "N",
                     kCGImagePropertyGPSLongitude: 0.0015, kCGImagePropertyGPSLongitudeRef: "W"] as [CFString: Any]
        CGImageDestinationAddImageFromSource(photo, source, 0, [kCGImagePropertyGPSDictionary: place] as CFDictionary)
        CGImageDestinationFinalize(photo)
        return bytes as Data
    }()

    private static var security: Report {
        var report = Report(message: "Anyone with a link to my list can also delete it.", destination: "security@example.org")
        report.security = true
        return report
    }

    private static var unconfirmed: Report {
        var report = Report(subject: FeedbackTitle(text: "Collection page won’t load"),
                            message: "The collection page stays blank when I open it from a link.",
                            destination: "https://catalog.example")
        report.frozen = try! report.sentCopy()
        return report
    }

    private static func sent(_ title: String, _ message: String, to destination: String = "https://catalog.example") -> Report {
        var report = Report(subject: FeedbackTitle(text: title), message: message, destination: destination)
        report.frozen = try! report.sentCopy()
        if report.handoverMatch() == nil {
            let id = report.frozen!.id.uuidString.lowercased()
            report.receipt = Receipt(received: "2026-12-23T18:04:00Z", ref: "#12",
                                     report: URL(string: destination + "/reports/" + id))
        }
        report.delivered = true
        return report
    }

    /// What each report’s conversation holds so far.
    private static let threads = OSAllocatedUnfairLock(initialState: [String: [[String: String]]]())

    /// Answers like a private receiver, slowly enough to see.
    static let connection = Connection { request in
        try await Task.sleep(for: .milliseconds(700))
        let url = request.url!, host = url.host() ?? ""
        let post = request.httpMethod == "POST"
        func answer(_ value: [String: Any], _ status: Int = 200) throws -> (Data, HTTPURLResponse) {
            (try JSONSerialization.data(withJSONObject: value), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        if url.path.contains("/reports/") {
            if post {
                let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                let id = body.range(of: #"(?<=\nid: ")[0-9a-f-]{36}"#, options: .regularExpression).map { String(body[$0]) } ?? UUID().uuidString
                threads.withLock { $0[url.path, default: []].append(["id": id, "from": "reporter", "time": Date().ISO8601Format(), "text": ""]) }
                return try answer([:], 201)
            }
            let added = threads.withLock { $0[url.path] ?? [] }
            let asks = Trackers.find(url) != nil
            let start = asks ? [
                ["id": "1", "from": "team", "time": "2026-12-24T20:15:00Z", "text": "Which list was it, and how many items does it have?"],
            ] : [
                ["id": "1", "from": "team", "time": "2026-12-23T19:30:00Z", "text": "Thanks. We can see it too."],
                ["id": "2", "from": "reporter", "time": "2026-12-23T19:53:00Z",
                 "text": "It happens every time with two filters, and about half the time with one.\n\nSwiping back does the same as the button."],
                ["id": "3", "from": "team", "time": "2026-12-24T17:20:00Z", "text": "That helped. This is fixed in 2.5."],
            ]
            return try answer(["report": url.absoluteString, "received": "2026-12-23T18:04:00Z", "ref": "#12",
                               "status": !asks ? "Fixed in 2.5" : added.isEmpty ? "Needs information" : "Received",
                               "page": "https://\(host)/reports", "needsReply": asks && added.isEmpty, "messages": start + added])
        }
        if post { return try answer(["ref": "#13"], 201) }
        var site: [String: Any] = ["send": ["url": "/feedback"], "visibility": "private"]
        if ["board.example", "feedback.example"].contains(host) {
            site["identity"] = ["why": "Hear back when it’s fixed.", "resource": "https://\(host)/"]
        }
        if host == "board.example" { site["visibility"] = "public" }
        return try answer(site)
    }
}
#endif
