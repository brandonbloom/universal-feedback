import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let descriptorLimit = 32 * 1024

extension SendCheck {
    static var schema: String {
        "https://brandonbloom.github.io/universal-feedback/spec/\(Wire.version)/destination.schema.json"
    }

    /// Extract advisory checks only. Delivery selection and trust remain with the caller.
    public static func parseDescriptor(_ data: Data) throws -> [Self] {
        guard data.count <= descriptorLimit,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["$schema"] as? String == schema else { throw FeedbackError.invalid }
        guard let entries = object["sendChecks"] as? [Any], entries.count <= 16 else { return [] }
        return unique(entries.compactMap { entry in
            guard let fields = entry as? [String: String],
                  let id = fields["id"], let message = fields["message"],
                  let requirement = fields["ifMissing"], let evidence = Evidence(rawValue: requirement),
                  fields.count == (fields["whenContains"] == nil ? 3 : 4) else { return nil }
            return Self(id: id, ifMissing: evidence, message: message, whenContains: fields["whenContains"])
        })
    }

    static func descriptorURL(_ site: URL) throws -> URL {
        guard var parts = URLComponents(url: site, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil,
              parts.scheme?.lowercased() == "https" ||
                (parts.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
        else { throw FeedbackError.invalid }
        parts.path = Wire.discover
        parts.query = nil
        parts.fragment = nil
        guard let url = parts.url else { throw FeedbackError.invalid }
        return url
    }

    /// Contact the configured origin only after the reporter explicitly requests discovery.
    public static func discover(at site: URL) async throws -> [Self] {
        let url = try descriptorURL(site)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 15
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = DescriptorReader(continuation)
            let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            session.dataTask(with: url).resume()
            session.finishTasksAndInvalidate()
        }
    }
}

// One task per session. URLSession serializes all callbacks on its default delegate queue.
private final class DescriptorReader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let result: CheckedContinuation<[SendCheck], Error>
    private var data = Data()
    private var failure: FeedbackError?

    init(_ result: CheckedContinuation<[SendCheck], Error>) {
        self.result = result
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        failure = .response(response.statusCode)
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(status) { failure = .response(status) }
        if response.expectedContentLength > descriptorLimit { failure = .invalid }
        completionHandler(failure == nil ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        guard chunk.count <= descriptorLimit - data.count else {
            failure = .invalid
            dataTask.cancel()
            return
        }
        data.append(chunk)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        result.resume(with: Result {
            if let failure { throw failure }
            if let error { throw error }
            return try SendCheck.parseDescriptor(data)
        })
    }
}
