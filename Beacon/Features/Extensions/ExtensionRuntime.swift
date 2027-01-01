import Foundation
import JavaScriptCore

nonisolated enum ExtensionRuntime {
    struct Limits {
        var seconds = 5.0
        /// For all requests of one run together.
        var requestSeconds = 30.0
        var parallelRequestCount = 16
        var fileSize = 16_000_000
        var resultSize = 4_000_000
        var itemCount = 1_000
    }

    enum Call: Sendable {
        case command(String, query: String?)
        case action(String, argument: String?)
    }

    struct Services: Sendable {
        var sender: ExtensionSender?
        var storage: ExtensionStorage?
        var textSettings: [String: String] = [:]
        var show: @Sendable ([ExtensionItem]) -> Void = { _ in }
    }

    /// Runs the script on a thread of its own, because it blocks the thread while it reads files or waits for an answer.
    static func run(
        _ call: Call,
        in installedExtension: InstalledExtension,
        services: Services
    ) async -> Result<[ExtensionItem], Error> {
        let cancellation = ExtensionCancellation()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    // Without the pool, the script and its data could stay in memory until the thread ends.
                    let result = autoreleasepool {
                        Result {
                            try cancellation.check()
                            return try run(
                                call, in: installedExtension, services: services, cancellation: cancellation
                            )
                        }
                    }
                    continuation.resume(returning: result)
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }

    private static func run(
        _ call: Call,
        in installedExtension: InstalledExtension,
        services: Services,
        cancellation: ExtensionCancellation
    ) throws -> [ExtensionItem] {
        let source: String
        do {
            source = try String(contentsOf: installedExtension.scriptURL, encoding: .utf8)
        } catch {
            throw ExtensionError.script("Could not read \(installedExtension.manifest.main).")
        }
        return try run(
            call,
            source: source,
            sourceURL: installedExtension.scriptURL,
            access: ExtensionAccess(permissions: installedExtension.permissions),
            services: services,
            cancellation: cancellation
        )
    }

    static func run(
        _ call: Call,
        source: String,
        sourceURL: URL? = nil,
        access: ExtensionAccess,
        services: Services = Services(),
        limits: Limits = Limits(),
        cancellation: ExtensionCancellation = ExtensionCancellation()
    ) throws -> [ExtensionItem] {
        guard let context = JSContext(), limitExecutionTime(of: context, to: limits.seconds) else {
            throw ExtensionError.script("Could not create a JavaScript context.")
        }
        // They block the thread or run compiled code, and no extension needs them.
        for name in ["Atomics", "SharedArrayBuffer", "WebAssembly"] {
            context.globalObject.deleteProperty(name)
        }
        var exceptionMessage: String?
        context.exceptionHandler = { _, exception in
            exceptionMessage = exception?.toString() ?? "Unknown error"
        }
        func throwScriptException() throws {
            if let exceptionMessage { throw ExtensionError.script(exceptionMessage) }
        }

        var commands: [String: JSValue] = [:]
        var actions: [String: JSValue] = [:]
        let registerCommand: Registration = { id, handler in commands[id] = handler }
        let registerAction: Registration = { id, handler in actions[id] = handler }
        defer {
            commands.removeAll()
            actions.removeAll()
        }
        let beacon = installAPI(
            in: context, access: access, services: services, limits: limits, cancellation: cancellation
        )
        beacon.setObject(registerCommand, forKeyedSubscript: "registerCommand" as NSString)
        beacon.setObject(registerAction, forKeyedSubscript: "registerAction" as NSString)

        context.evaluateScript(source, withSourceURL: sourceURL)
        try throwScriptException()

        let handler: JSValue?
        let argument: String?
        let missingHandler: ExtensionError
        switch call {
        case .command(let id, let query):
            (handler, argument, missingHandler) = (commands[id], query, .commandNotFound(id))
        case .action(let id, let value):
            (handler, argument, missingHandler) = (actions[id], value, .actionNotFound(id))
        }
        guard let handler, handler.isObject else { throw missingHandler }
        let result = handler.call(withArguments: argument.map { [$0] } ?? [])
        try throwScriptException()
        guard let result, !result.isUndefined, !result.isNull else { return [] }

        let json = stringify(result)?.toString()
        try throwScriptException()
        return try items(from: json, access: access, limits: limits)
    }

    private static func items(from json: String?, access: ExtensionAccess, limits: Limits) throws -> [ExtensionItem] {
        let items = try decodeItems(from: json, limits: limits)
        try validateActions(of: items, access: access)
        return items
    }

    private static func decodeItems(from json: String?, limits: Limits) throws -> [ExtensionItem] {
        guard let data = json?.data(using: .utf8) else {
            throw ExtensionError.invalidResult("The command result could not be encoded.")
        }
        guard data.count <= limits.resultSize else {
            throw ExtensionError.invalidResult("The command returned too much data.")
        }
        do {
            return Array(try JSONDecoder().decode([ExtensionItem].self, from: data).prefix(limits.itemCount))
        } catch {
            throw ExtensionError.invalidResult(String(describing: error))
        }
    }

    private static func validateActions(of items: [ExtensionItem], access: ExtensionAccess) throws {
        for item in items {
            try access.validate(item.action, title: item.title)
            for option in item.options ?? [] {
                try access.validate(option.action, title: option.title)
            }
        }
    }

    // MARK: - Host API

    private typealias Registration = @convention(block) (String, JSValue) -> Void

    private static func installAPI(
        in context: JSContext,
        access: ExtensionAccess,
        services: Services,
        limits: Limits,
        cancellation: ExtensionCancellation
    ) -> JSValue {
        let requestDeadline = Date(timeIntervalSinceNow: limits.requestSeconds)
        let beacon = JSValue(newObjectIn: context)!
        beacon.setObject(services.textSettings, forKeyedSubscript: "settings" as NSString)
        beacon.setObject(access.homeDirectory.path, forKeyedSubscript: "homeDirectory" as NSString)

        // Not limited to declared paths, so extensions can leave out projects that were deleted.
        let fileExists: @convention(block) (String) -> Bool = { path in
            FileManager.default.fileExists(atPath: access.expandingTilde(in: path))
        }
        beacon.setObject(fileExists, forKeyedSubscript: "fileExists" as NSString)

        let readFile: @convention(block) (String) -> Any = { path in
            throwingToScript {
                guard let text = try contentsOfFile(at: path, access: access, maximumSize: limits.fileSize) else {
                    return NSNull()
                }
                return text
            }
        }
        beacon.setObject(readFile, forKeyedSubscript: "readFile" as NSString)

        let querySQLite: @convention(block) (String, String) -> Any = { location, sql in
            throwingToScript { try queryDatabase(at: location, sql: sql, access: access, timeLimit: limits.seconds) }
        }
        beacon.setObject(querySQLite, forKeyedSubscript: "querySQLite" as NSString)

        func send(
            isPermitted: Bool, _ makeRequests: () throws -> [ExtensionRequest]
        ) throws -> [Result<ExtensionSender.Response, Error>] {
            guard isPermitted, let sender = services.sender else {
                throw ExtensionError.notPermitted("send data")
            }
            return try sender.waitForResponses(
                to: makeRequests(), seconds: requestDeadline.timeIntervalSinceNow, cancellation: cancellation
            )
        }
        let post: @convention(block) (String, JSValue) -> Any = { settingID, body in
            throwingToScript {
                try scriptValue(
                    of: send(isPermitted: access.permissions.usesAddresses) {
                        [ExtensionRequest(settingID: settingID, body: try json(from: body))]
                    }[0].get())
            }
        }
        beacon.setObject(post, forKeyedSubscript: "post" as NSString)

        let request: @convention(block) (String, JSValue) -> Any = { settingID, options in
            throwingToScript {
                try scriptValue(
                    of: send(isPermitted: access.permissions.request) {
                        [try extensionRequest(settingID: settingID, options: options)]
                    }[0].get())
            }
        }
        beacon.setObject(request, forKeyedSubscript: "request" as NSString)

        let requestAll: @convention(block) (JSValue) -> Any = { list in
            throwingToScript {
                try send(isPermitted: access.permissions.request) {
                    try extensionRequests(from: list, maximumCount: limits.parallelRequestCount)
                }.map { result in
                    switch result {
                    case .success(let response): scriptValue(of: response)
                    case .failure(let error): ["error": error.localizedDescription]
                    }
                }
            }
        }
        beacon.setObject(requestAll, forKeyedSubscript: "requestAll" as NSString)

        let show: @convention(block) (JSValue) -> Any = { value in
            throwingToScript {
                services.show(try items(from: stringify(value)?.toString(), access: access, limits: limits))
                return NSNull()
            }
        }
        beacon.setObject(show, forKeyedSubscript: "show" as NSString)

        installStorage(services.storage, in: beacon, cancellation: cancellation)
        context.setObject(beacon, forKeyedSubscript: "beacon" as NSString)
        installConsole(in: context)
        return beacon
    }

    private static func extensionRequest(settingID: String, options: JSValue) throws -> ExtensionRequest {
        guard options.isObject else { return ExtensionRequest(settingID: settingID, method: .get) }
        let body = options.objectForKeyedSubscript("body").flatMap { $0.isUndefined ? nil : $0 }
        return try ExtensionRequest(settingID: settingID, options: json(from: options), body: body.map(json))
    }

    private static func extensionRequests(from list: JSValue, maximumCount: Int) throws -> [ExtensionRequest] {
        let count = list.isArray ? Int(list.objectForKeyedSubscript("length").toInt32()) : 0
        guard (1...maximumCount).contains(count) else {
            throw ExtensionError.request("Send 1 to \(maximumCount) requests at a time.")
        }
        return try (0..<count).map { index in
            guard let options = list.objectAtIndexedSubscript(index), options.isObject,
                let settingID = options.objectForKeyedSubscript("setting"), settingID.isString
            else {
                throw ExtensionError.request("Every request must name the setting with its address.")
            }
            return try extensionRequest(settingID: settingID.toString(), options: options)
        }
    }

    private static func scriptValue(of response: ExtensionSender.Response) -> [String: Any] {
        [
            "status": response.status, "headers": response.headers, "text": response.text, "time": response.milliseconds
        ]
    }

    private static func installStorage(
        _ storage: ExtensionStorage?,
        in beacon: JSValue,
        cancellation: ExtensionCancellation
    ) {
        let load: @convention(block) () -> Any = {
            guard let context = JSContext.current(), let text = storage?.load(),
                let value = context.objectForKeyedSubscript("JSON")?.invokeMethod("parse", withArguments: [text]),
                !value.isUndefined
            else { return NSNull() }
            return value
        }
        beacon.setObject(load, forKeyedSubscript: "load" as NSString)

        let save: @convention(block) (JSValue) -> Any = { value in
            throwingToScript {
                guard let storage else { throw ExtensionError.storage("The extension cannot save data.") }
                try cancellation.check()
                try storage.save(String(decoding: json(from: value), as: UTF8.self))
                return NSNull()
            }
        }
        beacon.setObject(save, forKeyedSubscript: "save" as NSString)
    }

    private static func installConsole(in context: JSContext) {
        let log: @convention(block) () -> Void = {
            let message = (JSContext.currentArguments() as? [JSValue] ?? []).map { $0.toString() ?? "" }
            print("[Beacon extension]", message.joined(separator: " "))
        }
        let console = JSValue(newObjectIn: context)!
        for name in ["log", "info", "warn", "error"] {
            console.setObject(log, forKeyedSubscript: name as NSString)
        }
        context.setObject(console, forKeyedSubscript: "console" as NSString)
    }

    private static func contentsOfFile(at path: String, access: ExtensionAccess, maximumSize: Int) throws -> String? {
        guard let path = try access.readablePath(path) else { return nil }
        let values = try? URL(filePath: path).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        // Reading a pipe or a device could block forever.
        guard values?.isRegularFile == true, let size = values?.fileSize, size <= maximumSize else { return nil }
        return try? String(contentsOfFile: path, encoding: .utf8)
    }

    private static func queryDatabase(
        at location: String,
        sql: String,
        access: ExtensionAccess,
        timeLimit: Double
    ) throws -> [[String: Any]] {
        let location = try SQLiteReader.Location(location)
        guard let path = try access.readablePath(location.path) else {
            throw SQLiteReader.Failure(errorDescription: "\(location.path) does not exist.")
        }
        return try SQLiteReader.query(
            SQLiteReader.Location(path: path, isImmutable: location.isImmutable),
            sql: sql,
            timeLimit: timeLimit
        )
    }

    private static func stringify(_ value: JSValue) -> JSValue? {
        value.context.objectForKeyedSubscript("JSON")?.invokeMethod("stringify", withArguments: [value])
    }

    private static func json(from value: JSValue) throws -> Data {
        guard let json = stringify(value), json.isString, let text = json.toString() else {
            throw ExtensionError.request("The data must be JSON.")
        }
        return Data(text.utf8)
    }

    private static func throwingToScript(_ body: () throws -> Any) -> Any {
        do {
            return try body()
        } catch {
            if let context = JSContext.current() {
                context.exception = JSValue(newErrorFromMessage: error.localizedDescription, in: context)
            }
            return NSNull()
        }
    }

    /// JavaScriptCore exports this function without declaring it in a public header, so it is looked up by name.
    /// Without it a script could loop forever, so extensions do not run if it is ever removed.
    private static func limitExecutionTime(of context: JSContext, to seconds: Double) -> Bool {
        typealias SetTimeLimit =
            @convention(c) (
                JSContextGroupRef?, Double, UnsafeRawPointer?, UnsafeMutableRawPointer?
            ) -> Void
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2)
        guard let symbol = dlsym(defaultHandle, "JSContextGroupSetExecutionTimeLimit"),
            let group = JSContextGetGroup(context.jsGlobalContextRef)
        else { return false }
        unsafeBitCast(symbol, to: SetTimeLimit.self)(group, seconds, nil, nil)
        return true
    }
}
