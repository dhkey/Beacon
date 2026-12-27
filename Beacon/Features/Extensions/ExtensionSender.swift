import Foundation

/// Sends data for an extension to the addresses that the person entered in its settings.
nonisolated struct ExtensionSender: Sendable {
    struct Response: Equatable, Sendable {
        let status: Int
        /// The names are lowercase.
        var headers: [String: String] = [:]
        let text: String
        var milliseconds = 0.0
    }

    private static let maximumResponseSize = 1_000_000

    /// Keeps nothing: answers and secrets would stay in the shared cache after the extension is uninstalled.
    static let privateSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        return URLSession(configuration: configuration)
    }()

    let send: @Sendable (ExtensionRequest) async throws -> Response

    /// Sends requests to the addresses in the settings, together with the secrets of the extension.
    static func sending(
        with settings: [ExtensionManifest.Setting],
        values: [String: String],
        session: URLSession = privateSession
    ) -> ExtensionSender {
        ExtensionSender { extensionRequest in
            let settingID = extensionRequest.settingID
            guard settings.contains(where: { $0.id == settingID && $0.type == .url }),
                  let address = values[settingID].flatMap(URL.init) else {
                throw ExtensionError.request("The extension has no address for “\(settingID)” in its settings.")
            }
            let url = try ExtensionAccess.address(
                address, path: extensionRequest.path, query: extensionRequest.query
            )
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            request.httpMethod = extensionRequest.method.rawValue
            if let body = extensionRequest.body {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = body
            }
            for setting in settings where setting.type == .secret {
                guard let header = setting.header else { continue }
                request.setValue(values[setting.id].map(setting.headerValue), forHTTPHeaderField: header)
            }

            let (bytes, response) = try await session.bytes(for: request, delegate: Redirection())
            guard let response = response as? HTTPURLResponse else { throw unreadableAnswer }
            let data = try await data(from: bytes, expectedSize: response.expectedContentLength)
            var headers: [String: String] = [:]
            for case (let name as String, let value as String) in response.allHeaderFields {
                headers[name.lowercased()] = value
            }
            // A redirect that was not followed can name the address that the person entered.
            headers["location"] = nil
            return Response(status: response.statusCode, headers: headers, text: String(decoding: data, as: UTF8.self))
        }
    }

    private static let unreadableAnswer = ExtensionError.request("The server sent an answer that Beacon cannot read.")

    /// Stops as soon as the answer is too large, so it never fills the memory.
    private static func data(from bytes: URLSession.AsyncBytes, expectedSize: Int64) async throws -> Data {
        var data = Data()
        do {
            guard expectedSize <= maximumResponseSize else { throw unreadableAnswer }
            for try await byte in bytes {
                guard data.count < maximumResponseSize else { throw unreadableAnswer }
                data.append(byte)
            }
        } catch {
            bytes.task.cancel()
            throw error
        }
        return data
    }

    /// Sends the requests at the same time and waits for all responses, because scripts are synchronous. Never call it
    /// from the main actor or a task: the requests need a free thread to finish.
    func waitForResponses(to requests: [ExtensionRequest], seconds: Double) throws -> [Response] {
        guard seconds > 0 else {
            throw ExtensionError.request("The request was not sent, because the ones before it took too long.")
        }
        let outcome = Outcome()
        let task = Task.detached(priority: .userInitiated) {
            do {
                outcome.finish(with: .success(try await responses(to: requests)))
            } catch {
                outcome.finish(with: .failure(error))
            }
        }
        guard let result = outcome.wait(seconds: requests.compactMap(\.timeout).reduce(seconds, min)) else {
            task.cancel()
            throw ExtensionError.request("The answer took too long. The request may still have arrived.")
        }
        return try result.get()
    }

    private func responses(to requests: [ExtensionRequest]) async throws -> [Response] {
        try await withThrowingTaskGroup(of: (Int, Response).self) { group in
            for (index, request) in requests.enumerated() {
                group.addTask {
                    let start = ContinuousClock.now
                    var response = try await send(request)
                    response.milliseconds = start.duration(to: .now) / .milliseconds(1)
                    return (index, response)
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    /// Follows redirects only within the same server, so neither the data nor the secrets reach another one.
    final class Redirection: NSObject, URLSessionTaskDelegate {
        // The compiler of Xcode 26.6 crashes on the async version of this method.
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            let staysOnServer = Self.isSameServer(request.url, task.originalRequest?.url)
            completionHandler(staysOnServer ? request : nil)
        }

        static func isSameServer(_ url: URL?, _ other: URL?) -> Bool {
            guard let url = url.flatMap(server), let other = other.flatMap(server) else { return false }
            return url == other
        }

        private static func server(of url: URL) -> [String]? {
            guard let scheme = url.scheme?.lowercased(), let host = url.host()?.lowercased() else { return nil }
            let port = url.port ?? (scheme == "https" ? 443 : 80)
            return [scheme, host, String(port)]
        }
    }

    private final class Outcome: @unchecked Sendable {
        private let semaphore = DispatchSemaphore(value: 0)
        private var result: Result<[Response], Error>?

        func finish(with result: Result<[Response], Error>) {
            self.result = result
            semaphore.signal()
        }

        func wait(seconds: Double) -> Result<[Response], Error>? {
            semaphore.wait(timeout: .now() + seconds) == .success ? result : nil
        }
    }
}
