import Foundation
import Synchronization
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
        #"beacon.request("api", { timeout: 0 })"#,
        #"beacon.request("api", { query: { a: {} } })"#
    ])
    func invalidRequestsAreRefused(script: String) {
        let sender = ExtensionSender { _ in .init(status: 200, text: "") }
        #expect(throws: ExtensionError.self) { try evaluate(script, sender: sender) }
    }

    @Test(.timeLimit(.minutes(1))) func scriptsSendSeveralRequestsAtOnce() throws {
        let running = Mutex(0)
        let sender = ExtensionSender { request in
            running.withLock { $0 += 1 }
            // Every request waits for the others, so they finish only when they run at the same time.
            while running.withLock({ $0 }) < 3 { try await Task.sleep(for: .milliseconds(1)) }
            if request.path == "a" { try await Task.sleep(for: .milliseconds(50)) }
            return .init(status: 200, text: request.path)
        }
        let items = try evaluate(
            """
            ((answers) => answers.map(({ text }) => text).join() + (answers[0].time >= 50))(
              beacon.requestAll("api", [{ path: "a" }, { path: "b" }, { path: "c" }]))
            """,
            sender: sender
        )
        #expect(items.map(\.title) == ["a,b,ctrue"])
    }

    @Test(.timeLimit(.minutes(1))) func scriptsContinueAfterARequestThatTakesTooLong() throws {
        let sender = ExtensionSender { request in
            if request.path == "slow" { try await Task.sleep(for: .seconds(600)) }
            return .init(status: 200, text: request.path)
        }
        let items = try evaluate(
            """
            (() => {
              try {
                return beacon.requestAll("api", [{ path: "fast" }, { path: "slow", timeout: 0.1 }]).length;
              } catch {
                return beacon.request("api", { path: "next", timeout: 20 }).text;
              }
            })()
            """,
            sender: sender
        )
        #expect(items.map(\.title) == ["next"])
    }

    @Test func severalRequestsHaveTheLimitsOfOne() {
        let requests = Mutex(0)
        let sender = ExtensionSender { request in
            requests.withLock { $0 += 1 }
            return .init(status: 200, text: "")
        }
        for list in ["[]", "{}", "undefined", "Array(17).fill({})", #"[{}, { method: "CONNECT" }]"#] {
            #expect(throws: ExtensionError.self) {
                try evaluate(#"beacon.requestAll("api", \#(list)).length"#, sender: sender)
            }
        }
        #expect(throws: ExtensionError.self) {
            try evaluate(
                #"beacon.requestAll("api", [{}])"#, permissions: ExtensionPermissions(send: true), sender: sender
            )
        }
        #expect(requests.withLock { $0 } == 0)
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

    @Test func redirectsStayOnTheSameServer() {
        func isFollowed(to target: String) -> Bool {
            ExtensionSender.Redirection.isSameServer(URL(string: target), URL(string: Self.address))
        }
        #expect(isFollowed(to: "https://hook.example.com/next"))
        #expect(isFollowed(to: "HTTPS://HOOK.example.com:443/next"))
        for target in [
            "https://elsewhere.example.org/", "http://hook.example.com/next", "https://hook.example.com:8443/next"
        ] {
            #expect(!isFollowed(to: target))
        }
    }

    @Test func scriptsDoNotSeeWhereARedirectLeads() async throws {
        let sender = Self.sender { _ in (302, ["Location": "https://hook.example.com/other", "X-Kind": "Echo"], "") }
        let response = try await sender.send(ExtensionRequest(settingID: "webhook", method: .get))
        #expect(response == .init(status: 302, headers: ["x-kind": "Echo"], text: ""))
    }

    @Test func answersThatAreTooLargeAreRefused() async throws {
        let request = ExtensionRequest(settingID: "webhook", method: .get)
        let largest = Self.sender { _ in (200, [:], String(repeating: "a", count: 1_000_000)) }
        #expect(try await largest.send(request).text.count == 1_000_000)
        for headers in [[:], ["Content-Length": "1000001"]] {
            let sender = Self.sender { _ in (200, headers, String(repeating: "a", count: 1_000_001)) }
            await #expect(throws: ExtensionError.request("The server sent an answer that Beacon cannot read.")) {
                try await sender.send(request)
            }
        }
    }

    @Test func nothingIsSentWhenNoTimeIsLeft() async throws {
        let requests = Mutex(0)
        let sender = ExtensionSender { _ in
            requests.withLock { $0 += 1 }
            return .init(status: 200, text: "")
        }
        for seconds in [0, -1.0] {
            #expect(throws: ExtensionError.self) {
                try sender.waitForResponses(to: [ExtensionRequest(settingID: "webhook")], seconds: seconds)
            }
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(requests.withLock { $0 } == 0)
    }

    @Test func requestsLeaveNothingOnTheMac() {
        let configuration = ExtensionSender.privateSession.configuration
        #expect(configuration.urlCache == nil)
        #expect(configuration.httpCookieStorage == nil)
        #expect(configuration.urlCredentialStorage == nil)
    }

    @Test func fullRequestsNeedTheirOwnPermission() throws {
        let sender = ExtensionSender { _ in .init(status: 200, text: "ok") }
        let request = #"beacon.request("api").text"#
        let post = #"beacon.post("api", {}).text"#
        let sending = ExtensionPermissions(send: true)
        #expect(throws: ExtensionError.self) { try evaluate(request, permissions: sending, sender: sender) }
        #expect(try evaluate(post, permissions: sending, sender: sender).map(\.title) == ["ok"])
        #expect(try evaluate(post, sender: sender).map(\.title) == ["ok"])
    }

    // MARK: - Helpers

    private static func sender(respond: @escaping (URLRequest) -> StubProtocol.Response) -> ExtensionSender {
        .sending(with: [.webhook], values: ["webhook": address], session: StubProtocol.session(respond: respond))
    }

    private func evaluate(
        _ expression: String,
        permissions: ExtensionPermissions = ExtensionPermissions(request: true),
        sender: ExtensionSender
    ) throws -> [ExtensionItem] {
        try ExtensionRuntime.runCommand(
            "run",
            source: """
                beacon.registerCommand("run", () => {
                  const title = \(expression);
                  return [{ title, action: { type: "close" } }];
                });
                """,
            access: ExtensionAccess(permissions: permissions),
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
