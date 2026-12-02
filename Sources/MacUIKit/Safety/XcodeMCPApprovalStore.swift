import Foundation

/// Local record of the decision to allow one Xcode MCP press.
///
/// The file stores that decision. It is not a bypass token. `SafetyGuard`
/// still refuses every other bundle and every auth, privacy, and keychain dialog.
public struct XcodeMCPApprovalDecision: Codable, Equatable, Sendable {
    public var kind: String
    public var enabled: Bool
    public var bundleIdentifier: String
    public var updatedAt: String
    public var caller: String
    public var note: String

    public init(
        kind: String,
        enabled: Bool,
        bundleIdentifier: String,
        updatedAt: String,
        caller: String,
        note: String
    ) {
        self.kind = kind
        self.enabled = enabled
        self.bundleIdentifier = bundleIdentifier
        self.updatedAt = updatedAt
        self.caller = caller
        self.note = note
    }
}

public struct XcodeMCPApprovalAuditRecord: Codable, Equatable, Sendable {
    public var timestamp: String
    public var dialogText: String
    public var caller: String
    public var bundleIdentifier: String
    public var action: String
    public var title: String
    public var decision: String

    public init(
        timestamp: String,
        dialogText: String,
        caller: String,
        bundleIdentifier: String,
        action: String,
        title: String,
        decision: String
    ) {
        self.timestamp = timestamp
        self.dialogText = dialogText
        self.caller = caller
        self.bundleIdentifier = bundleIdentifier
        self.action = action
        self.title = title
        self.decision = decision
    }
}

enum XcodeMCPApprovalAudit {
    static let decisionKind = "allow-xcode-mcp-approval"

    static func timestamp(date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    static func append(_ record: XcodeMCPApprovalAuditRecord, to path: String) throws {
        let url = URL(fileURLWithPath: path)
        let directory = url.deletingLastPathComponent()
        if !directory.path.isEmpty && directory.path != "." {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode(record)
        data.append(0x0A)
        if FileManager.default.fileExists(atPath: path) {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            _ = try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } else {
            try data.write(to: url, options: .atomic)
        }
    }

    static func records(at path: String) throws -> [XcodeMCPApprovalAuditRecord] {
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        let text = try String(contentsOfFile: path, encoding: .utf8)
        let decoder = JSONDecoder()
        return try text.split(separator: "\n", omittingEmptySubsequences: true).map { line in
            try decoder.decode(XcodeMCPApprovalAuditRecord.self, from: Data(line.utf8))
        }
    }
}

/// Values copied into `SafetyContext` before `SafetyGuard.enforce`.
/// A missing file means the opt-in is off. There is no process-wide override.
public struct SafetySession: Equatable, Sendable {
    public var xcodeMCPApprovalEnabled: Bool
    public var caller: String
    public var auditLogPath: String?

    public init(
        xcodeMCPApprovalEnabled: Bool = false,
        caller: String = "macui",
        auditLogPath: String? = nil
    ) {
        self.xcodeMCPApprovalEnabled = xcodeMCPApprovalEnabled
        self.caller = caller
        self.auditLogPath = auditLogPath
    }

    public static let standard = SafetySession()

    public static func from(store: XcodeMCPApprovalStore, caller: String) -> SafetySession {
        SafetySession(
            xcodeMCPApprovalEnabled: store.isOptedIn(),
            caller: caller,
            auditLogPath: store.auditLogURL.path
        )
    }

    func applied(to context: SafetyContext) -> SafetyContext {
        var copy = context
        copy.xcodeMCPApprovalEnabled = xcodeMCPApprovalEnabled
        copy.caller = caller
        copy.auditLogPath = auditLogPath
        return copy
    }
}

public struct XcodeMCPApprovalStore: Sendable {
    public static let kind = "xcode-mcp-approval"
    public static let note = "This file records the local safety decision for pressing Allow on an Xcode MCP or agent sheet. It is not a way to skip a safety rule. It applies only to bundle com.apple.dt.Xcode."

    public static var onlyBundle: String { SafetyGuard.xcodeBundles[0] }

    public var directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public static func defaultDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let root = support ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
        return root.appendingPathComponent("macui", isDirectory: true)
    }

    public var decisionURL: URL {
        directory.appendingPathComponent("xcode-mcp-approval.json")
    }

    public var auditLogURL: URL {
        directory.appendingPathComponent("xcode-mcp-approval-audit.log")
    }

    public func load() -> XcodeMCPApprovalDecision? {
        guard let data = try? Data(contentsOf: decisionURL) else { return nil }
        return try? JSONDecoder().decode(XcodeMCPApprovalDecision.self, from: data)
    }

    /// True only for an enabled record whose bundle is exactly `com.apple.dt.Xcode`.
    public func isOptedIn() -> Bool {
        guard let decision = load() else { return false }
        guard decision.kind == Self.kind, decision.enabled else { return false }
        return SafetyGuard.isExactXcodeBundle(decision.bundleIdentifier)
    }

    @discardableResult
    public func enable(bundle: String, caller: String) throws -> XcodeMCPApprovalDecision {
        guard SafetyGuard.isExactXcodeBundle(bundle) else {
            throw MacUIError.invalidQuery(
                "allow-xcode-mcp-approval only accepts bundle \(Self.onlyBundle)"
            )
        }
        let decision = make(enabled: true, caller: caller)
        try write(decision)
        return decision
    }

    @discardableResult
    public func disable(caller: String) throws -> XcodeMCPApprovalDecision {
        let decision = make(enabled: false, caller: caller)
        try write(decision)
        return decision
    }

    private func make(enabled: Bool, caller: String) -> XcodeMCPApprovalDecision {
        XcodeMCPApprovalDecision(
            kind: Self.kind,
            enabled: enabled,
            bundleIdentifier: Self.onlyBundle,
            updatedAt: XcodeMCPApprovalAudit.timestamp(),
            caller: caller,
            note: Self.note
        )
    }

    private func write(_ decision: XcodeMCPApprovalDecision) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(decision)
        try data.write(to: decisionURL, options: .atomic)
    }
}

public enum XcodeMCPApprovalCommand: Equatable, Sendable {
    case enable(bundle: String, caller: String)
    case disable(caller: String)
    case status(caller: String)

    public static func parse(positionals: [String], flags: [String: String]) throws -> XcodeMCPApprovalCommand {
        let allowed: Set<String> = ["bundle", "caller"]
        if let extra = flags.keys.filter({ !allowed.contains($0) }).sorted().first {
            throw MacUIError.invalidQuery("--\(extra) is not valid for config")
        }
        guard let name = positionals.first, name == "allow-xcode-mcp-approval" else {
            throw MacUIError.invalidQuery(
                "usage: macui config allow-xcode-mcp-approval <enable|disable|status> [--bundle \(XcodeMCPApprovalStore.onlyBundle)] [--caller name]"
            )
        }
        let rest = Array(positionals.dropFirst())
        let caller = flags["caller"] ?? "macui"
        if caller.isEmpty {
            throw MacUIError.invalidQuery("--caller needs a value")
        }
        if let bundle = flags["bundle"] {
            guard SafetyGuard.isExactXcodeBundle(bundle) else {
                throw MacUIError.invalidQuery(
                    "allow-xcode-mcp-approval only accepts bundle \(XcodeMCPApprovalStore.onlyBundle)"
                )
            }
        }
        if rest.isEmpty {
            guard flags["bundle"] != nil else {
                throw MacUIError.invalidQuery(
                    "usage: macui config allow-xcode-mcp-approval enable --bundle \(XcodeMCPApprovalStore.onlyBundle)"
                )
            }
            return .enable(bundle: XcodeMCPApprovalStore.onlyBundle, caller: caller)
        }
        guard rest.count == 1 else {
            throw MacUIError.invalidQuery("unexpected arguments: \(rest.joined(separator: " "))")
        }
        switch rest[0] {
        case "enable":
            return .enable(bundle: XcodeMCPApprovalStore.onlyBundle, caller: caller)
        case "disable":
            return .disable(caller: caller)
        case "status":
            return .status(caller: caller)
        default:
            throw MacUIError.invalidQuery(
                "unknown config action \"\(rest[0])\". Expected enable, disable, or status."
            )
        }
    }
}
