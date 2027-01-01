import Foundation
import Synchronization
import Testing
@testable import Beacon

struct ExtensionRuntimeTests {
    private let access = ExtensionAccess(permissions: .recentItems)

    @Test func runtimeReturnsItemsFromTheRegisteredCommand() throws {
        let items = try ExtensionRuntime.runCommand("open-recent", source: ExtensionScript.recentItems, access: access)

        #expect(items.map(\.title) == ["Alpha", "Beta"])
        #expect(items[0].subtitle == "~/alpha")
        #expect(items[0].action == .open(target: "~/alpha", application: "com.example.editor"))
        #expect(items[1].action == .open(target: "https://example.com/beta", application: nil))
    }

    @Test func runtimeReportsScriptErrorsAndMissingCommands() {
        #expect(throws: ExtensionError.commandNotFound("missing")) {
            try ExtensionRuntime.runCommand("missing", source: ExtensionScript.recentItems, access: access)
        }
        #expect(throws: ExtensionError.self) {
            try ExtensionRuntime.runCommand(
                "broken",
                source: """
                    beacon.registerCommand("broken", () => { throw new Error("boom"); });
                    """, access: access)
        }
        #expect(throws: ExtensionError.self) {
            try ExtensionRuntime.runCommand(
                "unsupported",
                source: """
                    beacon.registerCommand("unsupported", () => [{ title: "Run", action: { type: "shell" } }]);
                    """, access: access)
        }
        #expect(
            (try? ExtensionRuntime.runCommand(
                "empty",
                source: """
                    beacon.registerCommand("empty", () => undefined);
                    """, access: access)) == [])
    }

    @MainActor
    @Test(arguments: ["open-recent", "missing", "broken"])
    func runtimeReleasesTheScriptAfterARun(commandID: String) async throws {
        let script =
            ExtensionScript.recentItems + """
                beacon.registerCommand("broken", () => { throw new Error("boom"); });
                """
        weak var releasedWithScript: ReleaseProbe?
        autoreleasepool {
            let probe = ReleaseProbe()
            releasedWithScript = probe
            let sender = ExtensionSender { _ in
                withExtendedLifetime(probe) { ExtensionSender.Response(status: 200, text: "") }
            }
            _ = try? ExtensionRuntime.runCommand(commandID, source: script, access: access, sender: sender)
        }

        // JavaScriptCore can release the script on a thread of its own.
        try await waitUntil { releasedWithScript == nil }
    }

    @Test func scriptsShowItemsBeforeTheyFinish() throws {
        let shown = Mutex<[[String]]>([])
        let items = try ExtensionRuntime.runCommand(
            "count",
            source: """
                beacon.registerCommand("count", () => {
                  const item = (title) => ({ title, action: { type: "close" } });
                  beacon.show([item("1")]);
                  beacon.show([item("1"), item("2")]);
                  return [item("3")];
                });
                """, access: access, show: { items in shown.withLock { $0.append(items.map(\.title)) } })

        #expect(shown.withLock { $0 } == [["1"], ["1", "2"]])
        #expect(items.map(\.title) == ["3"])
    }

    @Test func scriptsCannotShowItemsThatAreNotAllowed() {
        let shown = Mutex(0)
        for item in [
            #"{ title: "Link", action: { type: "open", target: "https://other.com" } }"#,
            #"{ title: "Seen", action: { type: "paste", text: "Hidden" } }"#,
            #"{ title: "No action" }"#
        ] {
            #expect(throws: ExtensionError.self) {
                try ExtensionRuntime.runCommand(
                    "show",
                    source: """
                        beacon.registerCommand("show", () => { beacon.show([\(item)]); return []; });
                        """, access: access, show: { _ in shown.withLock { $0 += 1 } })
            }
        }
        #expect(shown.withLock { $0 } == 0)
    }

    @Test func runtimeReadsFilesAndSQLiteDatabases() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let textURL = directory.appending(path: "notes.txt")
        try "Gamma".write(to: textURL, atomically: true, encoding: .utf8)
        let databaseURL = directory.appending(path: "state.db")
        try createSQLiteDatabase(
            at: databaseURL,
            running: """
                CREATE TABLE items (name TEXT, position INTEGER);
                INSERT INTO items VALUES ('Delta', 2), ('Epsilon', 1);
                """)

        let items = try ExtensionRuntime.runCommand(
            "read",
            source: """
                beacon.registerCommand("read", () => {
                  const rows = beacon.querySQLite("\(databaseURL.path)", "SELECT name FROM items ORDER BY position");
                  const names = [beacon.readFile("\(textURL.path)"), ...rows.map((row) => row.name)];
                  if (beacon.readFile("\(directory.path)/missing.txt") !== null) names.push("unexpected");
                  if (!beacon.fileExists("\(textURL.path)")) names.push("unexpected");
                  return names.map((name) => ({ title: name, action: { type: "open", target: "/" } }));
                });
                """, access: access(home: directory))

        #expect(items.map(\.title) == ["Gamma", "Epsilon", "Delta"])
    }

    @Test func sqliteErrorsCanBeCaughtByTheScript() throws {
        let items = try ExtensionRuntime.runCommand(
            "query",
            source: """
                beacon.registerCommand("query", () => {
                  try {
                    beacon.querySQLite("/nonexistent/state.db", "SELECT 1");
                    return [];
                  } catch (error) {
                    return [{ title: "caught", action: { type: "open", target: "/" } }];
                  }
                });
                """, access: access)

        #expect(items.map(\.title) == ["caught"])
    }

    @Test func sqliteQueriesCannotWriteFiles() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let databaseURL = directory.appending(path: "state.db")
        try createSQLiteDatabase(at: databaseURL, running: "CREATE TABLE items (name TEXT)")
        let copyURL = directory.appending(path: "copy.db")

        let items = try ExtensionRuntime.runCommand(
            "query",
            source: """
                beacon.registerCommand("query", () => {
                  try {
                    beacon.querySQLite("\(databaseURL.path)", "VACUUM INTO '\(copyURL.path)'");
                    return [];
                  } catch (error) {
                    return [{ title: String(error.message), action: { type: "open", target: "/" } }];
                  }
                });
                """, access: access(home: directory))

        #expect(items.map(\.title) == ["Only statements that read the database are allowed."])
        #expect(!FileManager.default.fileExists(atPath: copyURL.path))
    }

    @Test func actionTargetsResolveToPathsAndURLs() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path

        #expect(ExtensionAction.url(forTarget: "/tmp/project") == URL(filePath: "/tmp/project"))
        #expect(ExtensionAction.url(forTarget: "~/project")?.path == home + "/project")
        #expect(ExtensionAction.url(forTarget: "vscode://file/tmp/project")?.scheme == "vscode")
        #expect(ExtensionAction.url(forTarget: "relative/project") == nil)
    }

    @Test func optionsMayOpenOnlyWhatThePermissionsList() {
        #expect(throws: ExtensionError.self) {
            try ExtensionRuntime.runCommand(
                "open-recent",
                source: """
                    beacon.registerCommand("open-recent", () => [{
                      title: "Alpha",
                      action: { type: "open", target: "https://example.com/alpha" },
                      options: [{ title: "Elsewhere", action: { type: "open", target: "https://example.org/alpha" } }],
                    }]);
                    """, access: access)
        }
    }

    @Test func scriptsPasteOnlyTheTextTheyShow() throws {
        func run(_ item: String) throws -> [ExtensionItem] {
            try ExtensionRuntime.runCommand(
                "run",
                source: "beacon.registerCommand('run', () => [\(item)]);",
                access: ExtensionAccess(permissions: ExtensionPermissions())
            )
        }
        #expect(try run("{ title: 'a', action: { type: 'paste', text: 'a' } }").map(\.action) == [.paste("a")])
        #expect(throws: ExtensionError.self) { try run("{ title: 'a', action: { type: 'paste', text: 'b' } }") }
        #expect(throws: ExtensionError.self) {
            try run(
                """
                { title: 'a', action: { type: 'copy', text: 'a' }, \
                options: [{ title: 'a', action: { type: 'paste', text: 'b' } }] }
                """)
        }
    }

    @Test func actionsGetTheirArgumentAndAreSeparateFromCommands() throws {
        let source = """
            beacon.registerCommand("list", () => [
              { title: "Start", action: { type: "run", action: "start", argument: "7" } },
            ]);
            beacon.registerAction("start", (id) => [{ title: `Started ${id}`, action: { type: "close" } }]);
            """
        let items = try ExtensionRuntime.run(.command("list", query: nil), source: source, access: access)
        #expect(items.map(\.action) == [.run(action: "start", argument: "7")])
        let result = try ExtensionRuntime.run(.action("start", argument: "7"), source: source, access: access)
        #expect(result.map(\.title) == ["Started 7"])
        #expect(result.map(\.action) == [.close])

        #expect(throws: ExtensionError.actionNotFound("list")) {
            try ExtensionRuntime.run(.action("list", argument: nil), source: source, access: access)
        }
        #expect(throws: ExtensionError.commandNotFound("start")) {
            try ExtensionRuntime.run(.command("start", query: nil), source: source, access: access)
        }
    }

    @Test func scriptsKeepDataAndReadTextSettings() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "data/test.json")
        let services = ExtensionRuntime.Services(storage: ExtensionStorage(file: file), textSettings: ["name": "Ada"])
        func run(_ body: String) throws -> String? {
            try ExtensionRuntime.run(
                .command("run", query: nil),
                source: """
                    beacon.registerCommand("run", () => {
                      \(body)
                      return [{ title: String(title), action: { type: "close" } }];
                    });
                    """,
                access: access,
                services: services
            ).first?.title
        }
        #expect(try run("const title = beacon.load();") == "null")
        #expect(try run("beacon.save({ count: 2 }); const title = beacon.settings.name;") == "Ada")
        #expect(try run("const title = beacon.load().count;") == "2")
        #expect(try run("const title = beacon.settings.token;") == "undefined")
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)

        #expect(throws: ExtensionError.self) { try run("beacon.save('a'.repeat(1_000_001)); const title = '';") }
        #expect(throws: ExtensionError.self) { try run("beacon.save(undefined); const title = '';") }
        #expect(try run("const title = beacon.load().count;") == "2")
    }

    // MARK: - Helpers

    private func access(home: URL) -> ExtensionAccess {
        ExtensionAccess(permissions: ExtensionPermissions(read: ["~"]), homeDirectory: home)
    }
}

private final class ReleaseProbe: Sendable {}
