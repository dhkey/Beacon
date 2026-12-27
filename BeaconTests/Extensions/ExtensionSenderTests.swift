import Foundation
import Testing
@testable import Beacon

@Suite(.serialized)
struct ExtensionSenderTests {
    private static let address = "https://hook.example.com/secret"

    @Test func scriptsPostJSONAndReadTheResponse() throws {
        let sender = ExtensionSender { request in
            let text = request.settingID + String(decoding: request.body ?? Data(), as: UTF8.self)
            return .init(status: 201, headers: ["x-kind": "echo"], text: text)
        }
        let items = try run(query: "Hi", permissions: ExtensionPermissions(send: true), sender: sender)
        #expect(items.map(\.title) == [#"201 echo webhook{"query":"Hi"}"#])
    }

    @Test func requestsNeedThePermission() {
        let sender = ExtensionSender { _ in .init(status: 200, text: "") }
        #expect(throws: ExtensionError.self) {
            try run(query: "Hi", permissions: ExtensionPermissions(), sender: sender)
        }
        #expect(throws: ExtensionError.self) {
            try run(query: "Hi", permissions: ExtensionPermissions(send: true), sender: nil)
        }
    }

    @Test(.timeLimit(.minutes(1))) func slowRequestsAreStopped() {
        let sender = ExtensionSender { _ in
            try await Task.sleep(for: .seconds(600))
            return .init(status: 200, text: "")
        }
        #expect(throws: ExtensionError.self) {
            try run(
                query: "Hi",
                permissions: ExtensionPermissions(send: true),
                sender: sender,
                limits: ExtensionRuntime.Limits(requestSeconds: 0.1)
            )
        }
    }

    @Test func requestsGoOnlyToTheAddressOfTheSettingAndHaveTheSecret() async throws {
        let sender = ExtensionSender.sending(
            with: [.webhook, .token],
            values: ["webhook": Self.address, "token": "s3cret"],
            session: StubProtocol.session { request in
                #expect(request.httpMethod == "POST")
                #expect(request.url?.absoluteString == Self.address)
                #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
                #expect(request.value(forHTTPHeaderField: "X-Token") == "s3cret")
                return (422, ["X-Kind": "Echo"], "Hi!")
            }
        )
        #expect(try await sender.send(ExtensionRequest(settingID: "webhook", body: Data("{}".utf8)))
            == .init(status: 422, headers: ["x-kind": "Echo"], text: "Hi!"))
        for settingID in ["token", "other"] {
            await #expect(throws: ExtensionError.self) { try await sender.send(ExtensionRequest(settingID: settingID)) }
        }
    }

    @Test func scriptsChooseTheMethodPathAndQuery() throws {
        let sender = ExtensionSender { request in
            #expect(request == ExtensionRequest(
                settingID: "api", method: .put, path: "items/7", query: ["limit": "5", "all": "true", "q": "a b"],
                body: Data(#"{"done":true}"#.utf8)
            ))
            return .init(status: 200, text: "ok")
        }
        let items = try evaluate(
            """
            beacon.request("api", {
              method: "PUT", path: "items/7", query: { limit: 5, all: true, q: "a b" }, body: { done: true },
            }).text
            """,
            sender: sender
        )
        #expect(items.map(\.title) == ["ok"])

        let plainSender = ExtensionSender { request in
            #expect(request == ExtensionRequest(settingID: "api", method: .get))
            return .init(status: 200, text: "plain")
        }
        #expect(try evaluate(#"beacon.request("api").text"#, sender: plainSender).map(\.title) == ["plain"])
    }

    @Test(arguments: [
        #"beacon.request("api", { body: {} })"#,
        #"beacon.request("api", { method: "CONNECT" })"#,
        #"beacon.request("api", { query: { a: {} } })"#
    ])
    func invalidRequestsAreRefused(script: String) {
        let sender = ExtensionSender { _ in .init(status: 200, text: "") }
        #expect(throws: ExtensionError.self) { try evaluate(script, sender: sender) }
    }

    @Test func pathsStayBelowTheAddressOfTheSetting() throws {
        func address(_ root: String, _ path: String, _ query: [String: String] = [:]) throws -> String {
            try ExtensionAccess.address(URL(string: root)!, path: path, query: query).absoluteString
        }
        #expect(try address("https://example.com/hook?key=1", "") == "https://example.com/hook?key=1")
        #expect(try address("https://example.com", "api/items") == "https://example.com/api/items")
        #expect(try address("https://example.com/v2/", "items", ["pg[limit]": "1&a=b+c"])
            == "https://example.com/v2/items?pg%5Blimit%5D=1%26a%3Db%2Bc")
        #expect(try address("https://example.com/v2?key=1", "items", ["a": "b"])
            == "https://example.com/v2/items?key=1&a=b")
        #expect(try address("https://example.com/v2", "%2e%2e/a?b#c@d:1\\е")
            == "https://example.com/v2/%252e%252e/a%3Fb%23c%40d%3A1%5C%D0%B5")
        for path in ["/items", "//evil.example.org", "../admin", "items/../../admin", "items/.", "items/"] {
            #expect(throws: ExtensionError.self) { try address("https://example.com/v2", path) }
        }
    }

    @Test func secretsGoAfterTheirAuthenticationScheme() async throws {
        let sender = ExtensionSender.sending(
            with: [.webhook, .init(id: "token", title: "Token", type: .secret, header: "Authorization", scheme: "Token")],
            values: ["webhook": Self.address, "token": "s3cret"],
            session: StubProtocol.session { request in
                #expect(request.httpMethod == "GET")
                #expect(request.url?.absoluteString == Self.address + "/items")
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Token s3cret")
                #expect(request.value(forHTTPHeaderField: "Content-Type") == nil)
                return (200, [:], "")
            }
        )
        let request = ExtensionRequest(settingID: "webhook", method: .get, path: "items")
        #expect(try await sender.send(request).status == 200)
    }

    @Test func secretsStayWithTheirServerAfterARedirect() {
        let redirection = ExtensionSender.Redirection(secretHeaders: ["X-Token"])
        func secret(afterRedirectTo target: String) -> String? {
            var request = URLRequest(url: URL(string: target)!)
            request.setValue("s3cret", forHTTPHeaderField: "X-Token")
            return redirection.request(request, redirectedFrom: URL(string: Self.address))
                .value(forHTTPHeaderField: "X-Token")
        }
        #expect(secret(afterRedirectTo: "https://hook.example.com/next") == "s3cret")
        #expect(secret(afterRedirectTo: "https://elsewhere.example.org/") == nil)
    }

    // MARK: - Helpers

    private func evaluate(_ expression: String, sender: ExtensionSender) throws -> [ExtensionItem] {
        try ExtensionRuntime.runCommand(
            "run",
            source: """
                beacon.registerCommand("run", () => {
                  const title = \(expression);
                  return [{ title, action: { type: "close" } }];
                });
                """,
            access: ExtensionAccess(permissions: ExtensionPermissions(send: true)),
            sender: sender
        )
    }

    private func run(
        query: String,
        permissions: ExtensionPermissions,
        sender: ExtensionSender?,
        limits: ExtensionRuntime.Limits = ExtensionRuntime.Limits()
    ) throws -> [ExtensionItem] {
        try ExtensionRuntime.runCommand(
            "run",
            source: """
                beacon.registerCommand("run", (query) => {
                  const { status, headers, text } = beacon.post("webhook", { query });
                  const title = `${status} ${headers["x-kind"]} ${text}`;
                  return [{ title, action: { type: "copy", text } }];
                });
                """,
            query: query,
            access: ExtensionAccess(permissions: permissions),
            sender: sender,
            limits: limits
        )
    }
}

/// Answers requests without the network. The tests that use it run one after another.
private final class StubProtocol: URLProtocol, @unchecked Sendable {
    typealias Response = (status: Int, headers: [String: String], body: String)
    nonisolated(unsafe) private static var respond: ((URLRequest) -> Response)?

    static func session(respond: @escaping (URLRequest) -> Response) -> URLSession {
        self.respond = respond
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let response = Self.respond?(request), let url = request.url else { return }
        let httpResponse = HTTPURLResponse(
            url: url, statusCode: response.status, httpVersion: nil, headerFields: response.headers
        )!
        client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(response.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
