import XCTest
import UFB

final class DestinationPluginTests: XCTestCase {
    func testSharedGitHubExamples() throws {
        struct Example: Decodable {
            let input: String
            let github: String?
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("spec/examples/destinations.json"))
        for example in try JSONDecoder().decode([Example].self, from: data) {
            let matches = DestinationPlugin.matches(example.input)
            XCTAssertEqual(matches.filter { $0.pluginID == "github" }.map(\.url.absoluteString),
                           [example.github].compactMap { $0 }, example.input)
            if let url = example.github {
                XCTAssertEqual(matches.count, 1, example.input)
                XCTAssertEqual(DestinationPlugin.matches(url), matches, example.input)
            }
        }
    }

    func testGitHubPaths() {
        for pattern in DestinationPlugin.github.patterns {
            XCTAssertEqual(DestinationPlugin.github.matches(pattern).first?.name, "owner/repo", pattern)
        }
        for bad in ["user/-/issues", "user/repo#fragment", "user/repo?text", "github.com/user/repo/issues/..",
                    "github.com/user/repo/tree/%2e%2e", "github.com/user/repo/tree/main%2Fpath",
                    "https://github.com/user/repo/blob/main\\path", "github.com/OrgS/name",
                    "ufb+github://github.com/user/repo/issues", "github.com/user/repo%2fname"] {
            XCTAssertTrue(DestinationPlugin.github.matches(bad).isEmpty, bad)
        }
    }

    func testBuiltIns() {
        XCTAssertEqual(DestinationPlugin.matches(" mailto:Sam+tag@example.org ").map(\.name), ["Sam+tag@example.org"])
        XCTAssertEqual(DestinationPlugin.matches("Sam+tag@example.org").map(\.url.absoluteString),
                       ["mailto:Sam+tag@example.org"])
        XCTAssertEqual(DestinationPlugin.matches("https://EXAMPLE.org:443/page?private#form").map(\.url.absoluteString),
                       ["https://example.org"])
        XCTAssertEqual(DestinationPlugin.matches("example.org:8800/path").map(\.url.absoluteString),
                       ["https://example.org:8800"])
        for bad in ["", "127.0.0.1:5000", "mailto:a@b.org?body=secret", "https://u:p@example.org/path"] {
            XCTAssertTrue(DestinationPlugin.matches(bad).isEmpty, bad)
        }
    }

    func testAmbiguity() {
        let alternate = DestinationPlugin(id: "alt", name: "Alternate", scheme: "ufb+alt", patterns: ["owner/repo"]) { _ in
            [("B", URL(string: "ufb+alt:b")!), ("A", URL(string: "ufb+alt:a")!), ("A", URL(string: "ufb+alt:a")!)]
        }
        let plugins: [DestinationPlugin] = [.github, alternate]
        let matches = DestinationPlugin.matches("owner/repo", in: plugins)
        XCTAssertEqual(matches.map(\.name), ["A", "B", "owner/repo"])
        XCTAssertEqual(matches, DestinationPlugin.matches("owner/repo", in: plugins.reversed()))
        XCTAssertEqual(DestinationPlugin.matches("ufb+github://github.com/owner/repo", in: plugins).map(\.pluginID),
                       ["github"])
        XCTAssertTrue(DestinationPlugin.matches("ufb+unknown:abc", in: plugins).isEmpty)
    }
}
