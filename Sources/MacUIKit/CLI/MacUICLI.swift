import Foundation

public protocol CLIOutput: Sendable {
    func writeStdout(_ text: String)
    func writeStderr(_ text: String)
}

public struct StandardCLIOutput: CLIOutput {
    public init() {}

    public func writeStdout(_ text: String) {
        FileHandle.standardOutput.write(Data(text.utf8))
    }

    public func writeStderr(_ text: String) {
        FileHandle.standardError.write(Data(text.utf8))
    }
}

public final class CaptureOutput: CLIOutput, @unchecked Sendable {
    private let lock = NSLock()
    private var standardOut = ""
    private var standardError = ""

    public init() {}

    public func writeStdout(_ text: String) {
        lock.lock()
        standardOut += text
        lock.unlock()
    }

    public func writeStderr(_ text: String) {
        lock.lock()
        standardError += text
        lock.unlock()
    }

    public func stdoutText() -> String {
        lock.lock()
        defer { lock.unlock() }
        return standardOut
    }

    public func stderrText() -> String {
        lock.lock()
        defer { lock.unlock() }
        return standardError
    }
}

public enum MacUICLI {
    public static func run(
        _ arguments: [String],
        driver explicitDriver: UIDriver? = nil,
        output: any CLIOutput = StandardCLIOutput(),
        decisions: XcodeMCPApprovalStore? = nil,
        makeDriver: (@Sendable (SafetySession) -> UIDriver?)? = nil
    ) async -> Int32 {
        do {
            let parsed = try ParsedCommand.parse(arguments)
            switch parsed.command {
            case .help:
                output.writeStdout(helpText)
                return 0
            case .version:
                output.writeStdout("macui \(MacUIDefaults.version)\n")
                return 0
            case .safetyRules:
                if parsed.pretty {
                    output.writeStdout(SafetyGuard.rulesPlainText())
                } else {
                    output.writeStdout(try json(SafetyGuard.rulesDocument()))
                }
                return 0
            case .permissions:
                return try await permissions(parsed: parsed, driver: explicitDriver, output: output)
            case .config:
                let store = decisions ?? XcodeMCPApprovalStore(directory: XcodeMCPApprovalStore.defaultDirectory())
                return try handleConfig(parsed, store: store, output: output)
            case .apps, .tree, .find, .press, .setValue, .focus, .menu, .key, .wait, .screenshot, .run, .xcode:
                let session = session(for: parsed, decisions: decisions)
                guard let driver = resolvedDriver(
                    explicit: explicitDriver,
                    session: session,
                    makeDriver: makeDriver
                ) else {
                    return fail(
                        MacUIError.requiresMacOS(parsed.command.rawValue),
                        pretty: parsed.pretty,
                        output: output
                    )
                }
                if parsed.command == .xcode {
                    return try await xcode(parsed, driver: driver, output: output)
                }
                return try await perform(parsed, driver: driver, output: output)
            }
        } catch let error as SafetyBlockedError {
            return fail(error, pretty: arguments.contains("--pretty"), output: output)
        } catch {
            let pretty = arguments.contains("--pretty")
            return fail(error, pretty: pretty, output: output)
        }
    }

    static func liveDriver(session: SafetySession = .standard) -> UIDriver? {
        #if os(macOS)
        UIDriver(backend: LiveAXBackend(), session: session)
        #else
        nil
        #endif
    }

    /// The explicit driver wins, including its session. The live driver, or
    /// `makeDriver` in tests, receives the session loaded from the local decision.
    private static func resolvedDriver(
        explicit: UIDriver?,
        session: SafetySession,
        makeDriver: (@Sendable (SafetySession) -> UIDriver?)?
    ) -> UIDriver? {
        if let explicit {
            return explicit
        }
        if let makeDriver {
            return makeDriver(session)
        }
        return liveDriver(session: session)
    }

    private static func session(for parsed: ParsedCommand, decisions: XcodeMCPApprovalStore?) -> SafetySession {
        let store = decisions ?? XcodeMCPApprovalStore(directory: XcodeMCPApprovalStore.defaultDirectory())
        return SafetySession.from(store: store, caller: parsed.flags["caller"] ?? "macui")
    }

    private static func perform(
        _ parsed: ParsedCommand,
        driver: UIDriver,
        output: any CLIOutput
    ) async throws -> Int32 {
        switch parsed.command {
        case .help, .version, .safetyRules, .permissions, .config, .xcode:
            throw MacUIError.backend("internal command dispatch")
        case .apps:
            try rejectExtra(parsed)
            let apps = try await driver.applications()
            if parsed.pretty {
                output.writeStdout(prettyApps(apps))
            } else {
                output.writeStdout(try json(AppsBody(ok: true, apps: apps)))
            }
            return 0
        case .tree:
            try rejectExtra(parsed, allowingPositionals: 0)
            let app = try required(parsed, "app", "--app is required")
            let depth = try optionalInt(parsed, "depth")
            let root = try await driver.tree(app: app, depth: depth)
            if parsed.pretty {
                output.writeStdout(prettyTree(root))
            } else {
                output.writeStdout(try json(TreeBody(ok: true, depth: depth ?? MacUIDefaults.treeDepth, root: root)))
            }
            return 0
        case .find:
            let app = try required(parsed, "app", "--app is required")
            let selector = try selector(from: parsed)
            let matches = try await driver.find(app: app, selector: selector)
            if parsed.pretty {
                output.writeStdout(prettyMatches(matches))
            } else {
                output.writeStdout(try json(FindBody(ok: true, count: matches.count, matches: matches)))
            }
            return 0
        case .press, .focus:
            let app = try required(parsed, "app", "--app is required")
            let selector = try selector(from: parsed)
            let element: ElementSnapshot
            if parsed.command == .press {
                element = try await driver.press(app: app, selector: selector)
            } else {
                element = try await driver.focus(app: app, selector: selector)
            }
            return emitAction(parsed, action: parsed.command.rawValue, element: element, output: output)
        case .setValue:
            let app = try required(parsed, "app", "--app is required")
            let (selector, text) = try setValueArguments(parsed)
            let element = try await driver.setValue(app: app, selector: selector, value: text)
            return emitAction(parsed, action: "set-value", element: element, output: output)
        case .menu:
            try rejectQueryFlags(parsed)
            let app = try required(parsed, "app", "--app is required")
            guard parsed.positionals.count == 1 else {
                throw MacUIError.invalidMenu("usage: macui menu --app App \"File > New\"")
            }
            let items = try MenuPath.parse(parsed.positionals[0])
            try await driver.menu(app: app, items: items)
            let body = ActionBody(ok: true, action: "menu", path: nil, role: "AXMenuItem", title: items.joined(separator: " > "))
            if parsed.pretty {
                output.writeStdout("menu \(items.joined(separator: " > "))\n")
            } else {
                output.writeStdout(try json(body))
            }
            return 0
        case .key:
            try rejectQueryFlags(parsed)
            let app = try required(parsed, "app", "--app is required")
            guard parsed.positionals.count == 1 else {
                throw MacUIError.invalidKey("usage: macui key --app App cmd+shift+k")
            }
            let combo = try KeyCombo.parse(parsed.positionals[0])
            try await driver.key(app: app, combo: combo)
            let body = ActionBody(ok: true, action: "key", path: nil, role: nil, title: combo.canonical)
            if parsed.pretty {
                output.writeStdout("key \(combo.canonical)\n")
            } else {
                output.writeStdout(try json(body))
            }
            return 0
        case .wait:
            let app = try required(parsed, "app", "--app is required")
            let selector = try selector(from: parsed)
            let timeout = try optionalDouble(parsed, "timeout") ?? MacUIDefaults.waitTimeoutSeconds
            let element = try await driver.wait(app: app, selector: selector, timeout: timeout)
            return emitAction(parsed, action: "wait", element: element, output: output)
        case .screenshot:
            try rejectQueryFlags(parsed)
            guard parsed.positionals.isEmpty else {
                throw MacUIError.invalidQuery("screenshot does not take a positional argument")
            }
            let outputPath = parsed.flags["output"] ?? parsed.flags["o"] ?? "macui-screenshot.png"
            let request = ScreenshotRequest(
                app: parsed.flags["app"],
                window: parsed.flags["window"],
                outputPath: outputPath,
                overlay: parsed.bools.contains("overlay")
            )
            let result = try await driver.screenshot(request)
            if parsed.pretty {
                output.writeStdout("wrote \(result.outputPath) (\(result.width)x\(result.height), \(result.captureBackend))\n")
            } else {
                output.writeStdout(try json(ScreenshotBody(ok: true, screenshot: result)))
            }
            return 0
        case .run:
            try rejectQueryFlags(parsed)
            guard parsed.positionals.count == 1 else {
                throw MacUIError.invalidScript("usage: macui run script.json")
            }
            let url = URL(fileURLWithPath: parsed.positionals[0])
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                throw MacUIError.invalidScript("could not read \(parsed.positionals[0])")
            }
            let script = try AutomationScript.load(from: data)
            let report = await ScriptRunner().run(script, driver: driver)
            if parsed.pretty {
                output.writeStdout(prettyScript(report))
            } else {
                output.writeStdout(try json(report))
            }
            return report.exitCode
        }
    }

    private static func xcode(
        _ parsed: ParsedCommand,
        driver: UIDriver,
        output: any CLIOutput
    ) async throws -> Int32 {
        var flags = parsed.flags
        flags.removeValue(forKey: "caller")
        let action = try XcodeCommand.parse(positionals: parsed.positionals, flags: flags)
        let result = await XcodeRunner(driver: driver).run(action)
        if parsed.pretty {
            output.writeStdout(prettyXcode(result))
        } else {
            output.writeStdout(try json(result))
        }
        return result.exitCode
    }

    private static func handleConfig(
        _ parsed: ParsedCommand,
        store: XcodeMCPApprovalStore,
        output: any CLIOutput
    ) throws -> Int32 {
        let command = try XcodeMCPApprovalCommand.parse(positionals: parsed.positionals, flags: parsed.flags)
        switch command {
        case .enable(let bundle, let caller):
            _ = try store.enable(bundle: bundle, caller: caller)
            return try emitConfig("enable", store: store, pretty: parsed.pretty, output: output)
        case .disable(let caller):
            _ = try store.disable(caller: caller)
            return try emitConfig("disable", store: store, pretty: parsed.pretty, output: output)
        case .status:
            return try emitConfig("status", store: store, pretty: parsed.pretty, output: output)
        }
    }

    private static func emitConfig(
        _ command: String,
        store: XcodeMCPApprovalStore,
        pretty: Bool,
        output: any CLIOutput
    ) throws -> Int32 {
        let decision = store.load()
        let body = ConfigBody(
            ok: true,
            command: command,
            enabled: store.isOptedIn(),
            bundleIdentifier: XcodeMCPApprovalStore.onlyBundle,
            recordedEnabled: decision?.enabled,
            recordedBundle: decision?.bundleIdentifier,
            caller: decision?.caller,
            updatedAt: decision?.updatedAt,
            path: store.decisionURL.path,
            auditLog: store.auditLogURL.path,
            note: XcodeMCPApprovalStore.note
        )
        if pretty {
            output.writeStdout(prettyConfig(body))
        } else {
            output.writeStdout(try json(body))
        }
        return 0
    }

    private static func permissions(
        parsed: ParsedCommand,
        driver: UIDriver?,
        output: any CLIOutput
    ) async throws -> Int32 {
        try rejectExtra(parsed)
        let report: PermissionReport
        let exitCode: Int32
        let ok: Bool
        if let driver = driver ?? liveDriver() {
            report = await driver.permissions()
            ok = true
            exitCode = 0
        } else {
            report = PermissionReport(
                accessibility: .unavailable,
                screenRecording: .unavailable,
                instructions: PermissionInstructions.text,
                promptsOrModifiesTCC: false,
                probe: "unavailable on this OS"
            )
            ok = false
            exitCode = 2
        }
        let body = PermissionBody(
            ok: ok,
            accessibility: report.accessibility,
            screenRecording: report.screenRecording,
            promptsOrModifiesTCC: report.promptsOrModifiesTCC,
            probe: report.probe,
            instructions: report.instructions,
            exitCode: exitCode
        )
        if parsed.pretty {
            output.writeStdout(prettyPermissions(body))
        } else {
            output.writeStdout(try json(body))
        }
        if !ok {
            output.writeStderr("\(MacUIError.requiresMacOS("permissions").description)\n")
        }
        return exitCode
    }

    private static func emitAction(
        _ parsed: ParsedCommand,
        action: String,
        element: ElementSnapshot,
        output: any CLIOutput
    ) -> Int32 {
        let body = ActionBody(
            ok: true,
            action: action,
            path: element.path,
            role: element.role,
            title: element.title ?? element.label
        )
        if parsed.pretty {
            output.writeStdout("\(action) \(element.role) \(element.path) \(element.title ?? "")\n")
            return 0
        }
        do {
            output.writeStdout(try json(body))
        } catch {
            return fail(error, pretty: false, output: output)
        }
        return 0
    }

    private static func fail(_ error: Error, pretty: Bool, output: any CLIOutput) -> Int32 {
        if let blocked = error as? SafetyBlockedError {
            let body = ErrorBody(
                ok: false,
                blocked: true,
                rule: blocked.rule.rawValue,
                error: blocked.message,
                exitCode: SafetyBlockedError.exitCode
            )
            writeFailure(body, pretty: pretty, fallback: blocked.message, output: output)
            return SafetyBlockedError.exitCode
        }
        let message = (error as? MacUIError)?.description ?? String(describing: error)
        let code = exitCode(for: error)
        let body = ErrorBody(ok: false, blocked: false, rule: nil, error: message, exitCode: code)
        writeFailure(body, pretty: pretty, fallback: message, output: output)
        return code
    }

    private static func exitCode(for error: Error) -> Int32 {
        guard let error = error as? MacUIError else { return 1 }
        switch error {
        case .requiresMacOS:
            return 2
        case .appNotFound, .ambiguousApp, .elementNotFound, .ambiguousMatch, .disabled,
             .timeout, .invalidQuery, .invalidPath, .invalidKey, .invalidMenu,
             .invalidScript, .backend, .missingFlag:
            return 1
        }
    }

    private static func writeFailure(
        _ body: ErrorBody,
        pretty: Bool,
        fallback: String,
        output: any CLIOutput
    ) {
        if pretty {
            output.writeStdout(fallback.hasSuffix("\n") ? fallback : fallback + "\n")
            return
        }
        if let text = try? json(body) {
            output.writeStdout(text)
        } else {
            output.writeStderr(fallback + "\n")
        }
    }

    private static func json<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        guard let text = String(data: data, encoding: .utf8) else {
            throw MacUIError.backend("could not encode JSON")
        }
        return text + "\n"
    }

    private static func required(_ parsed: ParsedCommand, _ name: String, _ message: String) throws -> String {
        guard let value = parsed.flags[name], !value.isEmpty else {
            throw MacUIError.missingFlag(message)
        }
        return value
    }

    private static func optionalInt(_ parsed: ParsedCommand, _ name: String) throws -> Int? {
        guard let raw = parsed.flags[name] else { return nil }
        guard let value = Int(raw), value >= 0 else {
            throw MacUIError.invalidQuery("--\(name) expects an integer >= 0")
        }
        return value
    }

    private static func optionalDouble(_ parsed: ParsedCommand, _ name: String) throws -> Double? {
        guard let raw = parsed.flags[name] else { return nil }
        guard let value = Double(raw), value >= 0 else {
            throw MacUIError.invalidQuery("--\(name) expects a number >= 0")
        }
        return value
    }

    private static func selector(from parsed: ParsedCommand) throws -> ElementSelector {
        let queryKeys = ["role", "title", "identifier", "label", "contains"]
        let hasFlags = queryKeys.contains { parsed.flags[$0] != nil }
        if hasFlags && !parsed.positionals.isEmpty {
            throw MacUIError.invalidQuery("pass either a query string or field flags, not both")
        }
        if hasFlags {
            let query = ElementQuery(
                role: parsed.flags["role"],
                title: parsed.flags["title"],
                identifier: parsed.flags["identifier"],
                label: parsed.flags["label"],
                contains: parsed.flags["contains"]
            )
            if query.isEmpty {
                throw MacUIError.invalidQuery("query has no fields")
            }
            return .query(query)
        }
        guard parsed.positionals.count == 1 else {
            throw MacUIError.invalidQuery("expected one path or query")
        }
        return try ElementSelector.parse(parsed.positionals[0])
    }

    private static func setValueArguments(_ parsed: ParsedCommand) throws -> (ElementSelector, String) {
        let queryKeys = ["role", "title", "identifier", "label", "contains"]
        let hasFlags = queryKeys.contains { parsed.flags[$0] != nil }
        if hasFlags {
            guard parsed.positionals.count == 1 else {
                throw MacUIError.invalidQuery("usage: macui set-value --app App --identifier field \"text\"")
            }
            let query = ElementQuery(
                role: parsed.flags["role"],
                title: parsed.flags["title"],
                identifier: parsed.flags["identifier"],
                label: parsed.flags["label"],
                contains: parsed.flags["contains"]
            )
            return (.query(query), parsed.positionals[0])
        }
        guard parsed.positionals.count == 2 else {
            throw MacUIError.invalidQuery("usage: macui set-value --app App <query> <text>")
        }
        return (try ElementSelector.parse(parsed.positionals[0]), parsed.positionals[1])
    }

    private static func rejectExtra(_ parsed: ParsedCommand, allowingPositionals: Int = 0) throws {
        try rejectQueryFlags(parsed)
        if parsed.positionals.count != allowingPositionals {
            throw MacUIError.invalidQuery("unexpected arguments: \(parsed.positionals.joined(separator: " "))")
        }
    }

    private static func rejectQueryFlags(_ parsed: ParsedCommand) throws {
        for key in ["role", "title", "identifier", "label", "contains"] where parsed.flags[key] != nil {
            throw MacUIError.invalidQuery("--\(key) is not valid for \(parsed.command.rawValue)")
        }
    }

    private static func prettyApps(_ apps: [AppInfo]) -> String {
        if apps.isEmpty { return "No regular GUI applications are running.\n" }
        var lines = ["name\tbundle id\tpid\tprocess"]
        for app in apps {
            lines.append("\(app.name)\t\(app.bundleIdentifier ?? "")\t\(app.pid)\t\(app.processName)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func prettyTree(_ root: ElementSnapshot) -> String {
        var lines: [String] = []
        func walk(_ node: ElementSnapshot, depth: Int) {
            let pad = String(repeating: "  ", count: depth)
            let title = node.title ?? node.label ?? ""
            let secure = node.secure ? " secure" : ""
            let redacted = node.valueRedacted ? " value-redacted" : ""
            let value = node.value.map { " value=\($0)" } ?? ""
            let identifier = node.identifier.map { " id=\($0)" } ?? ""
            let enabled = node.enabled ? "" : " disabled"
            lines.append(
                "\(pad)\(node.path) \(node.role)\(title.isEmpty ? "" : " \"\(title)\"")\(identifier)\(value)\(enabled)\(secure)\(redacted)"
            )
            for child in node.children {
                walk(child, depth: depth + 1)
            }
        }
        walk(root, depth: 0)
        return lines.joined(separator: "\n") + "\n"
    }

    private static func prettyMatches(_ matches: [ElementSnapshot]) -> String {
        if matches.isEmpty { return "No matches.\n" }
        return matches.map { "\($0.path)\t\($0.role)\t\($0.title ?? $0.label ?? "")" }.joined(separator: "\n") + "\n"
    }

    private static func prettyPermissions(_ body: PermissionBody) -> String {
        """
        accessibility: \(body.accessibility.rawValue)
        screen recording: \(body.screenRecording.rawValue)
        prompts or modifies TCC: \(body.promptsOrModifiesTCC)
        probe: \(body.probe)

        \(body.instructions)
        """
    }

    private static func prettyXcode(_ result: XcodeRunResult) -> String {
        var lines = ["\(result.command): \(result.summary)"]
        if let results = result.results {
            for item in results.items {
                lines.append("\(item.status)\t\(item.title)\t\(item.detail)")
            }
        }
        if let devices = result.devices {
            lines.append(contentsOf: devices)
        }
        if let texts = result.texts {
            lines.append(contentsOf: texts)
        }
        if let attempts = result.attempts {
            lines.append("attempts: \(attempts)")
        }
        lines.append("exit: \(result.exitCode)")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func prettyConfig(_ body: ConfigBody) -> String {
        """
        \(body.command): \(body.enabled ? "enabled" : "disabled")
        bundle: \(body.bundleIdentifier)
        recorded bundle: \(body.recordedBundle ?? "")
        caller: \(body.caller ?? "")
        updated: \(body.updatedAt ?? "")
        decision: \(body.path)
        audit: \(body.auditLog)
        \(body.note)

        """
    }

    private static func prettyScript(_ report: ScriptReport) -> String {
        var lines: [String] = []
        if let name = report.name { lines.append(name) }
        for step in report.steps {
            let state = step.ok ? "ok" : "failed"
            let rule = step.rule.map { " rule=\($0)" } ?? ""
            lines.append("[\(step.index)] \(step.action) \(state)\(rule)")
            lines.append(step.summary.trimmingCharacters(in: .newlines))
        }
        if let stopped = report.stoppedAt {
            lines.append("Stopped at step \(stopped). Later steps were not run.")
        } else {
            lines.append("Completed \(report.steps.count) steps.")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

private struct ParsedCommand {
    enum Name: String {
        case help
        case version
        case apps
        case tree
        case find
        case press
        case setValue = "set-value"
        case focus
        case menu
        case key
        case wait
        case screenshot
        case permissions
        case safetyRules = "safety-rules"
        case run
        case xcode
        case config
    }

    var pretty: Bool
    var command: Name
    var flags: [String: String]
    var bools: Set<String>
    var positionals: [String]

    static func parse(_ arguments: [String]) throws -> ParsedCommand {
        var args = Array(arguments.dropFirst())
        let pretty = args.contains("--pretty")
        args.removeAll { $0 == "--pretty" }
        if args.isEmpty || args[0] == "help" || args[0] == "--help" || args[0] == "-h" {
            return ParsedCommand(pretty: pretty, command: .help, flags: [:], bools: [], positionals: [])
        }
        if args[0] == "--version" || args[0] == "version" {
            return ParsedCommand(pretty: pretty, command: .version, flags: [:], bools: [], positionals: [])
        }
        guard let command = Name(rawValue: args[0]) else {
            throw MacUIError.invalidQuery("unknown command \"\(args[0])\". Run macui help.")
        }
        var flags: [String: String] = [:]
        var bools = Set<String>()
        var positionals: [String] = []
        var valueFlags: Set<String> = [
            "app", "depth", "role", "title", "identifier", "label", "contains",
            "timeout", "window", "output", "o",
        ]
        switch command {
        case .xcode:
            valueFlags.formUnion([
                "scheme", "destination", "only-testing", "until-failure", "navigator",
                "team", "tab", "select", "caller",
            ])
        case .config:
            valueFlags.formUnion(["bundle", "caller"])
        case .press, .setValue, .focus, .menu, .key, .run:
            valueFlags.insert("caller")
        default:
            break
        }
        let boolFlags: Set<String> = ["overlay"]
        var index = 1
        while index < args.count {
            let token = args[index]
            if token == "--" {
                positionals.append(contentsOf: args[(index + 1)...])
                break
            }
            if token.hasPrefix("-") {
                let name = token.hasPrefix("--") ? String(token.dropFirst(2)) : String(token.dropFirst())
                if boolFlags.contains(name) {
                    bools.insert(name)
                    index += 1
                    continue
                }
                guard valueFlags.contains(name) else {
                    throw MacUIError.invalidQuery("unknown flag --\(name)")
                }
                let next = index + 1
                guard next < args.count, !args[next].hasPrefix("-") else {
                    throw MacUIError.missingFlag("--\(name) needs a value")
                }
                if flags[name] != nil {
                    throw MacUIError.invalidQuery("duplicate flag --\(name)")
                }
                flags[name] = args[next]
                index += 2
                continue
            }
            positionals.append(token)
            index += 1
        }
        return ParsedCommand(
            pretty: pretty,
            command: command,
            flags: flags,
            bools: bools,
            positionals: positionals
        )
    }
}

private struct AppsBody: Encodable {
    var ok: Bool
    var apps: [AppInfo]
}

private struct TreeBody: Encodable {
    var ok: Bool
    var depth: Int
    var root: ElementSnapshot
}

private struct FindBody: Encodable {
    var ok: Bool
    var count: Int
    var matches: [ElementSnapshot]
}

private struct ActionBody: Encodable {
    var ok: Bool
    var action: String
    var path: String?
    var role: String?
    var title: String?
}

private struct ScreenshotBody: Encodable {
    var ok: Bool
    var screenshot: ScreenshotResult
}

private struct ErrorBody: Encodable {
    var ok: Bool
    var blocked: Bool
    var rule: String?
    var error: String
    var exitCode: Int32
}

private struct ConfigBody: Encodable {
    var ok: Bool
    var command: String
    var enabled: Bool
    var bundleIdentifier: String
    var recordedEnabled: Bool?
    var recordedBundle: String?
    var caller: String?
    var updatedAt: String?
    var path: String
    var auditLog: String
    var note: String
}

private struct PermissionBody: Encodable {
    var ok: Bool
    var accessibility: PermissionState
    var screenRecording: PermissionState
    var promptsOrModifiesTCC: Bool
    var probe: String
    var instructions: String
    var exitCode: Int32
}

private let helpText = """
macui \(MacUIDefaults.version) — inspect and drive macOS app UI

JSON on stdout is the default. --pretty prints plain text.
Safety refusals also print a fixed message on stderr and exit 3.
There is no override flag. Run `macui safety-rules` and read SAFETY.md.

Xcode MCP Allow sheets stay blocked unless a local decision enables them:
  macui config allow-xcode-mcp-approval enable --bundle com.apple.dt.Xcode [--caller name]
  macui config allow-xcode-mcp-approval disable [--caller name]
  macui config allow-xcode-mcp-approval status
The decision is off by default. It never applies to another bundle, to System
Settings, to auth or password prompts, or to Keychain dialogs. Each allowed
press is appended to the audit log. --caller names that press in the log.

  macui apps
  macui tree --app <name|bundle> [--depth N]
  macui find --app <name|bundle> [--role AXButton] [--title Run] [--identifier id]
            [--label Label] [--contains text]
  macui press --app <name|bundle> <path|query>
  macui set-value --app <name|bundle> <query> <text>
  macui focus --app <name|bundle> <query>
  macui menu --app <name|bundle> "File > New"
  macui key --app <name|bundle> cmd+shift+k
  macui wait --app <name|bundle> <query> [--timeout 10]
  macui screenshot [--app <name>] [--window <title>] [-o file.png] [--overlay]
  macui permissions
  macui safety-rules
  macui run script.json
  macui xcode scheme --select <scheme>
  macui xcode destination --select <destination>
  macui xcode simulator [--select <simulator>]
  macui xcode build [--scheme <scheme>] [--destination <destination>]
  macui xcode run [--scheme <scheme>] [--destination <destination>]
  macui xcode test [--scheme <scheme>] [--only-testing <id>] [--until-failure N]
  macui xcode stop
  macui xcode product <build|run|test|stop|clean|archive|profile|analyze>
  macui xcode results [--navigator report|issue|test]
  macui xcode signing [--team <team>]
  macui xcode settings --tab <accounts|components|intelligence>
  macui xcode organizer <archive|distribute|notarize> [--scheme <scheme>]
  macui xcode confirm <trust|replace|revert>

Queries are key=value pairs: role, title, identifier, label, contains.
Paths look like AXWindow[0]/AXButton[0]. A quoted title in a path is ignored.
Press, set-value, and focus require exactly one match.
wait polls every 200ms until a match is enabled. The interval is fixed.

Exit codes: 0 success, 1 error, 2 needs macOS, 3 blocked by a safety rule.
`xcode build`, `xcode test`, and `xcode results` exit 4 when the navigator reports a failure.
`xcode test --until-failure N` stops early when the named test fails and exits 4.
It exits 0 when every attempt passes. Build and test commands do not press Allow.

"""
