import XCTest
import UFB
@testable import Feedback

func answer(_ request: URLRequest, _ body: [String: Any], status: Int = 200) throws -> (Data, HTTPURLResponse) {
    (try JSONSerialization.data(withJSONObject: body),
     try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: status, httpVersion: nil, headerFields: nil)))
}

/// Receivers that need no network.
extension Connection {
    static let working = Connection { request in
        guard request.httpMethod == "POST" else { return try answer(request, ["send": ["url": "/feedback"]]) }
        return try answer(request, ["ref": "#1", "report": "/reports/1"], status: 201)
    }

    static let offline = Connection { _ in throw URLError(.notConnectedToInternet) }

    static let unused = Connection { _ in
        XCTFail("Unexpected receiver traffic")
        throw URLError(.cancelled)
    }
}

extension Evidence {
    init(name: String, mediaType: String, _ text: String = "Sample") {
        let bytes = Data(text.utf8)
        self.init(info: FileInfo(name: name, mediaType: mediaType, data: bytes), bytes: bytes)
    }
}
