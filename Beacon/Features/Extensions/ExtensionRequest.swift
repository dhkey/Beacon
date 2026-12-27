import Foundation

nonisolated struct ExtensionRequest: Equatable, Sendable {
    enum Method: String, Decodable, Sendable {
        case get = "GET"
        case post = "POST"
        case put = "PUT"
        case patch = "PATCH"
        case delete = "DELETE"
    }

    let settingID: String
    var method = Method.post
    var path = ""
    var query: [String: String] = [:]
    var body: Data?
    var timeout: Double?
}

nonisolated extension ExtensionRequest {
    private struct Options: Decodable {
        var method: Method?
        var path: String?
        var query: [String: QueryValue]?
        var timeout: Double?
    }

    private struct QueryValue: Decodable {
        let text: String

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Bool.self) {
                text = String(value)
            } else if let value = try? container.decode(Int.self) {
                text = String(value)
            } else if let value = try? container.decode(Double.self) {
                text = String(value)
            } else {
                text = try container.decode(String.self)
            }
        }
    }

    init(settingID: String, options: Data?, body: Data?) throws {
        let decoded: Options
        do {
            decoded = try options.map { try JSONDecoder().decode(Options.self, from: $0) } ?? Options()
        } catch {
            throw ExtensionError.request("The options of the request are not valid.")
        }
        self.init(
            settingID: settingID,
            method: decoded.method ?? .get,
            path: decoded.path ?? "",
            query: (decoded.query ?? [:]).mapValues(\.text),
            body: body,
            timeout: decoded.timeout
        )
        guard decoded.timeout.map({ $0 > 0 }) ?? true else {
            throw ExtensionError.request("The timeout of a request must be more than 0 seconds.")
        }
        guard body == nil || method != .get else {
            throw ExtensionError.request("A GET request cannot have a body.")
        }
    }
}
