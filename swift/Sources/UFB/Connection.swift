import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// How requests reach a site. Supply your own to add your app's sign-in.
///
/// A connection must refuse redirects, because a report goes only where the person agreed.
public struct Connection: Sendable {
    /// Performs one request. Wrap ``direct`` with it to add your app's sign-in.
    public let perform: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    /// Perform requests yourself. Return every answer, whatever its status.
    public init(_ perform: @escaping @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)) {
        self.perform = perform
    }

    /// Connect without cookies, saved passwords, a cache or redirects.
    public static let direct = direct(progress: nil)

    /// Connect directly, and hear how many bytes of each request have been sent.
    public static func direct(progress: (@Sendable (_ sent: Int, _ total: Int) -> Void)?) -> Connection {
        Connection { request in
            let exchange = Exchange(progress)
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { exchange.start(request, $0) }
            } onCancel: {
                exchange.cancel()
            }
        }
    }
}

/// The most that a site's answer may hold.
private let answerLimit = 4 << 20

// URLSession calls the delegate one method at a time. Only the task needs the lock.
private final class Exchange: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let progress: (@Sendable (Int, Int) -> Void)?
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var cancelled = false
    private var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
    private var data = Data()
    private var tooLong = false

    init(_ progress: (@Sendable (Int, Int) -> Void)?) { self.progress = progress }

    func start(_ request: URLRequest, _ continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>) {
        self.continuation = continuation
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)
        lock.lock()
        self.task = task
        let cancelled = cancelled
        lock.unlock()
        task.resume()
        if cancelled { task.cancel() }
        session.finishTasksAndInvalidate()
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
        task?.cancel()
    }

    // The redirect itself becomes the answer, which isn't a success.
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        progress?(Int(totalBytesSent), Int(totalBytesExpectedToSend))
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        guard data.count + chunk.count <= answerLimit else {
            tooLong = true
            dataTask.cancel()
            return
        }
        data.append(chunk)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if tooLong {
            continuation?.resume(throwing: URLError(.dataLengthExceedsMaximum))
        } else if let error {
            continuation?.resume(throwing: error)
        } else if let response = task.response as? HTTPURLResponse {
            continuation?.resume(returning: (data, response))
        } else {
            continuation?.resume(throwing: URLError(.badServerResponse))
        }
        continuation = nil
    }
}

/// An answer other than success.
public struct RefusedReport: LocalizedError, Equatable {
    public let status: Int
    /// The receiver's explanation. Show it as plain text and say who it is from.
    public let detail: String?
    /// Where a 401 says how to sign in, for ``LoginService/find(for:identity:refusal:using:)``.
    public internal(set) var resourceMetadata: URL?
    var scope: String?
    public var errorDescription: String? { "The receiver answered \(status)." }
}

extension Connection {
    func request(_ method: String, _ url: URL, type: String? = nil, body: Data? = nil,
                 timeout: TimeInterval = 60) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        if let type { request.setValue(type, forHTTPHeaderField: "Content-Type") }
        // Uploads can be slow. This limits only how long nothing moves.
        request.timeoutInterval = timeout
        let (data, response) = try await perform(request)
        guard (200..<300).contains(response.statusCode) else {
            let problem = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            var refusal = RefusedReport(status: response.statusCode, detail: (problem?["detail"] ?? problem?["message"]) as? String)
            if response.statusCode == 401, let challenge = response.value(forHTTPHeaderField: "WWW-Authenticate"),
               challenge.range(of: #"\bbearer\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
                refusal.resourceMetadata = parameter("resource_metadata", in: challenge).flatMap { try? resolve($0, from: url) }
                refusal.scope = parameter("scope", in: challenge)
            }
            throw refusal
        }
        return data
    }
}

/// Read name="value" from a header.
private func parameter(_ name: String, in header: String) -> String? {
    guard let found = header.range(of: #"(?<![\w-])\#(name)\s*=\s*("[^"]*"|[^\s,"]+)"#,
                                   options: [.regularExpression, .caseInsensitive]) else { return nil }
    let value = header[found].drop { $0 != "=" }.dropFirst().trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
    return value.isEmpty ? nil : value
}

/// Require HTTPS, or HTTP on this device.
func checkAddress(_ url: URL?) throws -> URL {
    guard let url = url?.absoluteURL, let host = url.host?.lowercased(), !host.isEmpty,
          url.user == nil, url.password == nil,
          url.scheme?.lowercased() == "https" || url.scheme?.lowercased() == "http" && isLoopback(host) else {
        throw InvalidReport("Use an HTTPS address.")
    }
    return url
}

/// Read a domain or the address of a page, as a person types it.
func pageAddress(_ page: String) throws -> URL {
    let text = page.trimmingCharacters(in: .whitespacesAndNewlines)
    return try checkAddress(URL(string: text.contains("://") ? text : "https://" + text))
}

/// Read an address from a site. A public one can't point into the person's own network.
func resolve(_ address: String, from base: URL) throws -> URL {
    let url = try checkAddress(URL(string: address, relativeTo: base))
    guard let host = url.host?.lowercased(), let start = base.host?.lowercased(),
          url.scheme == base.scheme && host == start && url.port == base.port || !isPrivate(host) || isLoopback(start)
    else { throw InvalidReport("This site points to a private address.") }
    return url
}

private func matches(_ host: String, _ pattern: String) -> Bool {
    host.range(of: pattern, options: .regularExpression) != nil
}

private func isLoopback(_ host: String) -> Bool {
    matches(host, #"\A(localhost|.+\.localhost|\[?::1\]?|127(\.[0-9]{1,3}){3})\z"#)
}

private func isPrivate(_ host: String) -> Bool {
    isLoopback(host) || host.hasSuffix(".local") ||
        matches(host, #"\A(0|10|127|169\.254|192\.168|172\.(1[6-9]|2[0-9]|3[01]))\."#) ||
        matches(host, #"\A[0-9]+\z|\A0x"#) ||  // One number is an IPv4 address too.
        host.contains(":") && matches(host, #"\A\[?(::|f[cd]|fe[89ab])"#)
}
