import Foundation
import ImageIO
import UFB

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
    enum Screen: String { case new, draft, email, github, account, asks, security, unconfirmed, sent }

    static var screen: Report? {
        UserDefaults.standard.string(forKey: "UFBSampleScreen").flatMap(Screen.init).map(report)
    }

    static func report(_ screen: Screen) -> Report {
        switch screen {
        case .new: Report(destination: "https://catalog.example")
        case .draft: story(to: "https://catalog.example", located: true)
        case .email: story(to: "sam@example.org")
        case .github: Report(message: "The search results disappear when I go back.", destination: "ufb+github://github.com/example/catalog")
        case .account: Report(message: "Can I sort the list by date?", destination: "https://feedback.example")
        case .asks: Report(message: "Can I sort the list by date?", destination: "https://board.example")
        case .security: security
        case .unconfirmed: unconfirmed
        case .sent: sent("Search filters reset on return", "Search loses my filters when I go back to the results.")
        }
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
            (sent("Sorting by date", "Sorting by date would help me find new results.", to: "sam@example.org"), 24 * 3),
            (sent("Results scroll position", "The results list scrolls back to the top."), 24 * 5),
        ]
        try? FileManager.default.createDirectory(at: library.folder, withIntermediateDirectories: true)
        for (report, age) in reports {
            var copy = report
            copy.modified = Date().addingTimeInterval(-age * hour)
            try? JSONEncoder().encode(copy).write(to: library.folder.appending(path: copy.id.uuidString))
        }
        return library
    }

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
        var report = sent("List stops loading", "The list stops loading after the first page.", to: "https://" + Household.origin.host()!)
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
        if report.email == nil { report.receipt = Receipt(received: "2026-12-23T18:04:00Z", ref: "#12") }
        report.delivered = true
        return report
    }

    /// Answers like a private receiver, slowly enough to see.
    static let connection = Connection { request in
        try await Task.sleep(for: .milliseconds(700))
        let host = request.url?.host() ?? ""
        let identity = ["board.example", "feedback.example"].contains(host)
            ? #", "identity": {"why": "Hear back when it’s fixed.", "resource": "https://\#(host)/"}"# : ""
        let post = request.httpMethod == "POST"
        let body = post ? ##"{"ref": "#13"}"## : #"{"send": {"url": "/feedback"}, "visibility": "private""# + identity + "}"
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: post ? 201 : 200, httpVersion: nil, headerFields: nil)!)
    }
}
#endif
