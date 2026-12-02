import Foundation

/// High-level Xcode commands. The queries below are the accessibility contract
/// exercised by the mock tree. They have not been compared with a live Xcode.
public enum XcodeNavigator: String, Codable, Equatable, Sendable, CaseIterable {
    case report
    case issue
    case test
}

public enum XcodeSettingsTab: String, Codable, Equatable, Sendable, CaseIterable {
    case accounts
    case components
    case intelligence
}

public enum XcodeOrganizerAction: String, Codable, Equatable, Sendable, CaseIterable {
    case archive
    case distribute
    case notarize
}

public enum XcodeConfirmButton: String, Codable, Equatable, Sendable, CaseIterable {
    case trust
    case replace
    case revert

    public var title: String {
        switch self {
        case .trust:
            "Trust"
        case .replace:
            "Replace"
        case .revert:
            "Revert"
        }
    }
}

public enum XcodeAction: Equatable, Sendable {
    case scheme(String)
    case destination(String)
    case simulatorList
    case simulatorSelect(String)
    case build(scheme: String?, destination: String?)
    case run(scheme: String?, destination: String?)
    case test(scheme: String?, destination: String?, onlyTesting: String?, untilFailure: Int?)
    case stop
    case product(String, scheme: String?, destination: String?)
    case results(XcodeNavigator)
    case signing(team: String?)
    case settings(XcodeSettingsTab)
    case organizer(XcodeOrganizerAction, scheme: String?)
    case confirm(XcodeConfirmButton)

    public var commandName: String {
        switch self {
        case .scheme:
            "scheme"
        case .destination:
            "destination"
        case .simulatorList, .simulatorSelect:
            "simulator"
        case .build:
            "build"
        case .run:
            "run"
        case .test:
            "test"
        case .stop:
            "stop"
        case .product:
            "product"
        case .results:
            "results"
        case .signing:
            "signing"
        case .settings:
            "settings"
        case .organizer:
            "organizer"
        case .confirm:
            "confirm"
        }
    }
}

public enum XcodeSurface {
    /// Must stay equal to `SafetyGuard.xcodeBundles`. The test locks that.
    public static let bundleIdentifier = "com.apple.dt.Xcode"

    public static let schemePopupQueries = [
        "identifier=schemePopUp",
        "role=AXPopUpButton title=Scheme",
        "role=AXPopUpButton contains=Scheme",
        "role=AXMenuButton contains=Scheme",
    ]

    public static let destinationPopupQueries = [
        "identifier=destinationPopUp",
        "role=AXPopUpButton title=Destination",
        "role=AXPopUpButton contains=Destination",
        "role=AXMenuButton contains=Destination",
    ]

    public static let reportNavigatorQueries = [
        "identifier=reportNavigatorButton",
        "role=AXButton title=\"Report Navigator\"",
        "role=AXRadioButton title=\"Report Navigator\"",
        "role=AXButton contains=\"Show the Report navigator\"",
        "role=AXRadioButton contains=\"Show the Report navigator\"",
    ]

    public static let issueNavigatorQueries = [
        "identifier=issueNavigatorButton",
        "role=AXButton title=\"Issue Navigator\"",
        "role=AXRadioButton title=\"Issue Navigator\"",
        "role=AXButton contains=\"Show the Issue navigator\"",
        "role=AXRadioButton contains=\"Show the Issue navigator\"",
    ]

    public static let testNavigatorQueries = [
        "identifier=testNavigatorButton",
        "role=AXButton title=\"Test Navigator\"",
        "role=AXRadioButton title=\"Test Navigator\"",
        "role=AXButton contains=\"Show the Test navigator\"",
        "role=AXRadioButton contains=\"Show the Test navigator\"",
    ]

    public static let reportListIdentifier = "reportNavigatorList"
    public static let issueListIdentifier = "issueNavigatorList"
    public static let testListIdentifier = "testNavigatorList"

    public static let signingTabQueries = [
        "identifier=signingCapabilitiesTab",
        "role=AXButton title=\"Signing & Capabilities\"",
        "role=AXRadioButton title=\"Signing & Capabilities\"",
        "role=AXButton contains=\"Signing & Capabilities\"",
    ]

    public static let signingTeamPopupQueries = [
        "identifier=signingTeamPopUp",
        "role=AXPopUpButton title=Team",
        "role=AXPopUpButton contains=Team",
    ]

    public static let signingSectionIdentifier = "signingSection"
    public static let settingsContentIdentifier = "settingsContent"

    public static let archivesTabQueries = [
        "identifier=archivesTab",
        "role=AXButton title=Archives",
        "role=AXRadioButton title=Archives",
    ]

    public static let distributeQueries = [
        "identifier=distributeAppButton",
        "role=AXButton title=\"Distribute App\"",
    ]

    public static let notarizeQueries = [
        "identifier=notarizeButton",
        "role=AXButton title=Notarize",
    ]

    public static let settingsMenu = "Xcode > Settings…"
    public static let organizerMenu = "Window > Organizer"

    public static func settingsTabQueries(_ tab: XcodeSettingsTab) -> [String] {
        switch tab {
        case .accounts:
            ["identifier=settingsAccountsTab", "role=AXButton title=Accounts", "role=AXRadioButton title=Accounts"]
        case .components:
            ["identifier=settingsComponentsTab", "role=AXButton title=Components", "role=AXRadioButton title=Components"]
        case .intelligence:
            [
                "identifier=settingsIntelligenceTab",
                "role=AXButton title=Intelligence",
                "role=AXRadioButton title=Intelligence",
            ]
        }
    }

    public static func teamItemQueries(_ team: String) -> [String] {
        let quoted = quote(team)
        return [
            "role=AXMenuItem title=\(quoted)",
            "role=AXButton title=\(quoted)",
        ]
    }

    public static func confirmQueries(_ button: XcodeConfirmButton) -> [String] {
        [
            "role=AXButton title=\(quote(button.title))",
            "role=AXButton identifier=\(button.rawValue)Button",
        ]
    }

    public static func productTitle(_ name: String) throws -> String {
        let map = [
            "build": "Build",
            "run": "Run",
            "test": "Test",
            "stop": "Stop",
            "clean": "Clean Build Folder",
            "archive": "Archive",
            "profile": "Profile",
            "analyze": "Analyze",
        ]
        guard let title = map[name.lowercased()] else {
            throw MacUIError.invalidQuery(
                "unknown product action \"\(name)\". Expected build, run, test, stop, clean, archive, profile, or analyze."
            )
        }
        return title
    }

    public static func menu(_ items: [String]) -> String {
        items.joined(separator: " > ")
    }

    public static func quote(_ value: String) -> String {
        if value.contains(where: \.isWhitespace) || value.contains("\"") {
            let escaped = value
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }
        return value
    }
}

public enum XcodeTestName {
    public static func lastComponent(_ onlyTesting: String) throws -> String {
        let parts = onlyTesting.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard var last = parts.last else {
            throw MacUIError.invalidQuery("--only-testing is empty")
        }
        if last.hasSuffix("()") {
            last = String(last.dropLast(2))
        }
        if last.isEmpty {
            throw MacUIError.invalidQuery("--only-testing is empty")
        }
        return last
    }
}

public enum XcodeQueryHit: Equatable, Sendable {
    case one(ElementSnapshot)
    case missing
    case ambiguous(query: String, count: Int)
}

public enum XcodeQuery {
    /// First query that matches exactly one element wins. A query that matches
    /// several elements is remembered and reported only when nothing matches one.
    public static func resolve(in root: ElementSnapshot, queries: [String]) -> XcodeQueryHit {
        var ambiguous: (String, Int)?
        for query in queries {
            guard let selector = try? ElementSelector.parse(query) else { continue }
            let hits = QueryMatcher.matches(in: root, selector: selector)
            if hits.count == 1 {
                return .one(hits[0])
            }
            if hits.count > 1, ambiguous == nil {
                ambiguous = (query, hits.count)
            }
        }
        if let ambiguous {
            return .ambiguous(query: ambiguous.0, count: ambiguous.1)
        }
        return .missing
    }

    /// The run control's title is `Run {test}`, `Run {test}()`, or `{test}`.
    public static func runButton(in root: ElementSnapshot, testName: String) -> XcodeQueryHit {
        let buttons = QueryMatcher.matches(
            in: root,
            selector: .query(ElementQuery(role: "AXButton"))
        )
        let wanted = testName.lowercased()
        let hits = buttons.filter { button in
            let title = (button.title ?? button.label ?? "").lowercased()
            return title == "run \(wanted)" || title == "run \(wanted)()" || title == wanted
        }
        if hits.count == 1, let only = hits.first {
            return .one(only)
        }
        if hits.count > 1 {
            return .ambiguous(query: "run \(testName)", count: hits.count)
        }
        return .missing
    }
}

public struct XcodeResultItem: Codable, Equatable, Sendable {
    public var title: String
    public var status: String
    public var detail: String

    public init(title: String, status: String, detail: String) {
        self.title = title
        self.status = status
        self.detail = detail
    }
}

public struct XcodeResultReport: Codable, Equatable, Sendable {
    public var navigator: String
    public var items: [XcodeResultItem]
    public var failureCount: Int
    public var warningCount: Int

    public init(navigator: String, items: [XcodeResultItem], failureCount: Int, warningCount: Int) {
        self.navigator = navigator
        self.items = items
        self.failureCount = failureCount
        self.warningCount = warningCount
    }

    public func matchingTitle(_ title: String) -> XcodeResultReport {
        let wanted = title.lowercased()
        let matched = items.filter { $0.title.lowercased() == wanted }
        return XcodeResultReport(
            navigator: navigator,
            items: matched,
            failureCount: matched.filter { $0.status == "failed" }.count,
            warningCount: matched.filter { $0.status == "warning" }.count
        )
    }
}

public enum XcodeResultReader {
    public static func classify(_ text: String) -> String {
        let folded = text.lowercased()
        if folded.contains("failed") || folded.contains("error") {
            return "failed"
        }
        if folded.contains("warning") {
            return "warning"
        }
        if folded.contains("succeeded") || folded.contains("passed") {
            return "passed"
        }
        return "info"
    }

    public static func exitCode(for report: XcodeResultReport, requireRows: Bool) -> Int32 {
        if requireRows && report.items.isEmpty {
            return 1
        }
        if report.failureCount > 0 {
            return 4
        }
        return 0
    }

    /// Reads `AXStaticText` rows under the list identifier. An unknown identifier
    /// yields an empty report so a build cannot look successful by accident.
    public static func read(
        root: ElementSnapshot,
        listIdentifier: String,
        navigator: String,
        containing needle: String? = nil
    ) -> XcodeResultReport {
        guard let list = find(identifier: listIdentifier, in: root) else {
            return XcodeResultReport(navigator: navigator, items: [], failureCount: 0, warningCount: 0)
        }
        var items: [XcodeResultItem] = []
        func walk(_ node: ElementSnapshot) {
            if node.role == "AXStaticText" {
                let title = node.title ?? node.label ?? node.identifier ?? ""
                let detail = [node.title, node.label, node.value]
                    .compactMap { $0 }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                if !detail.isEmpty {
                    let item = XcodeResultItem(
                        title: title.isEmpty ? detail : title,
                        status: classify(detail),
                        detail: detail
                    )
                    if let needle {
                        let haystack = (item.title + " " + item.detail).lowercased()
                        if haystack.contains(needle.lowercased()) {
                            items.append(item)
                        }
                    } else {
                        items.append(item)
                    }
                }
            }
            for child in node.children {
                walk(child)
            }
        }
        walk(list)
        return XcodeResultReport(
            navigator: navigator,
            items: items,
            failureCount: items.filter { $0.status == "failed" }.count,
            warningCount: items.filter { $0.status == "warning" }.count
        )
    }

    public static func texts(in root: ElementSnapshot, identifier: String) -> [String] {
        guard let node = find(identifier: identifier, in: root) else { return [] }
        var lines: [String] = []
        func walk(_ node: ElementSnapshot) {
            if node.role == "AXStaticText" {
                let line = [node.title, node.value]
                    .compactMap { $0 }
                    .filter { !$0.isEmpty }
                    .joined(separator: ": ")
                if !line.isEmpty {
                    lines.append(line)
                }
            }
            for child in node.children {
                walk(child)
            }
        }
        walk(node)
        return lines
    }

    public static func simulatorNames(in popup: ElementSnapshot) -> [String] {
        var names: [String] = []
        func walk(_ node: ElementSnapshot) {
            let title = node.title ?? node.label ?? ""
            if node.role != "AXPopUpButton", title.lowercased().contains("simulator") {
                names.append(title)
            }
            for child in node.children {
                walk(child)
            }
        }
        for child in popup.children {
            walk(child)
        }
        return names
    }

    private static func find(identifier: String, in node: ElementSnapshot) -> ElementSnapshot? {
        if node.identifier == identifier {
            return node
        }
        for child in node.children {
            if let found = find(identifier: identifier, in: child) {
                return found
            }
        }
        return nil
    }
}

public struct XcodeRunResult: Codable, Equatable, Sendable {
    public var ok: Bool
    public var command: String
    public var summary: String
    public var exitCode: Int32
    public var blocked: Bool
    public var rule: String?
    public var attempts: Int?
    public var results: XcodeResultReport?
    public var texts: [String]?
    public var devices: [String]?
    public var steps: [String]

    public init(
        ok: Bool,
        command: String,
        summary: String,
        exitCode: Int32,
        blocked: Bool = false,
        rule: String? = nil,
        attempts: Int? = nil,
        results: XcodeResultReport? = nil,
        texts: [String]? = nil,
        devices: [String]? = nil,
        steps: [String] = []
    ) {
        self.ok = ok
        self.command = command
        self.summary = summary
        self.exitCode = exitCode
        self.blocked = blocked
        self.rule = rule
        self.attempts = attempts
        self.results = results
        self.texts = texts
        self.devices = devices
        self.steps = steps
    }
}

public enum XcodeCommand {
    public static func parse(positionals: [String], flags: [String: String]) throws -> XcodeAction {
        guard let name = positionals.first else {
            throw MacUIError.invalidQuery(
                "usage: macui xcode <scheme|destination|simulator|build|run|test|stop|product|results|signing|settings|organizer|confirm>"
            )
        }
        let rest = Array(positionals.dropFirst())
        switch name {
        case "scheme":
            try rejectUnused(flags, allowing: ["select"])
            return .scheme(try selection(rest, flags, label: "scheme"))
        case "destination":
            try rejectUnused(flags, allowing: ["select"])
            return .destination(try selection(rest, flags, label: "destination"))
        case "simulator":
            try rejectUnused(flags, allowing: ["select"])
            if rest.isEmpty && flags["select"] == nil {
                return .simulatorList
            }
            return .simulatorSelect(try selection(rest, flags, label: "simulator"))
        case "build":
            try rejectExtra(rest)
            try rejectUnused(flags, allowing: ["scheme", "destination"])
            return .build(
                scheme: try optionalName(flags, "scheme"),
                destination: try optionalName(flags, "destination")
            )
        case "run":
            try rejectExtra(rest)
            try rejectUnused(flags, allowing: ["scheme", "destination"])
            return .run(
                scheme: try optionalName(flags, "scheme"),
                destination: try optionalName(flags, "destination")
            )
        case "test":
            try rejectExtra(rest)
            try rejectUnused(flags, allowing: ["scheme", "destination", "only-testing", "until-failure"])
            let only = try optionalName(flags, "only-testing")
            let until = try untilFailureCount(flags["until-failure"])
            if until != nil && only == nil {
                throw MacUIError.invalidQuery("--until-failure requires --only-testing")
            }
            return .test(
                scheme: try optionalName(flags, "scheme"),
                destination: try optionalName(flags, "destination"),
                onlyTesting: only,
                untilFailure: until
            )
        case "stop":
            try rejectExtra(rest)
            try rejectUnused(flags, allowing: [])
            return .stop
        case "product":
            guard rest.count == 1 else {
                throw MacUIError.invalidQuery(
                    "usage: macui xcode product <build|run|test|stop|clean|archive|profile|analyze>"
                )
            }
            try rejectUnused(flags, allowing: ["scheme", "destination"])
            return .product(
                try XcodeSurface.productTitle(rest[0]),
                scheme: try optionalName(flags, "scheme"),
                destination: try optionalName(flags, "destination")
            )
        case "results":
            try rejectExtra(rest)
            try rejectUnused(flags, allowing: ["navigator"])
            return .results(try navigator(flags["navigator"] ?? "report"))
        case "signing":
            try rejectExtra(rest)
            try rejectUnused(flags, allowing: ["team"])
            return .signing(team: try optionalName(flags, "team"))
        case "settings":
            try rejectExtra(rest)
            try rejectUnused(flags, allowing: ["tab"])
            guard let tab = flags["tab"], !tab.isEmpty else {
                throw MacUIError.invalidQuery(
                    "usage: macui xcode settings --tab accounts|components|intelligence"
                )
            }
            guard let parsed = XcodeSettingsTab(rawValue: tab.lowercased()) else {
                throw MacUIError.invalidQuery(
                    "unknown settings tab \"\(tab)\". Expected accounts, components, or intelligence."
                )
            }
            return .settings(parsed)
        case "organizer":
            guard rest.count == 1 else {
                throw MacUIError.invalidQuery("usage: macui xcode organizer <archive|distribute|notarize>")
            }
            guard let action = XcodeOrganizerAction(rawValue: rest[0].lowercased()) else {
                throw MacUIError.invalidQuery("unknown organizer action \"\(rest[0])\"")
            }
            switch action {
            case .archive:
                try rejectUnused(flags, allowing: ["scheme"])
                return .organizer(.archive, scheme: try optionalName(flags, "scheme"))
            case .distribute, .notarize:
                try rejectUnused(flags, allowing: [])
                return .organizer(action, scheme: nil)
            }
        case "confirm":
            guard rest.count == 1 else {
                throw MacUIError.invalidQuery("usage: macui xcode confirm <trust|replace|revert>")
            }
            guard let button = XcodeConfirmButton(rawValue: rest[0].lowercased()) else {
                throw MacUIError.invalidQuery(
                    "unknown confirm button \"\(rest[0])\". Expected trust, replace, or revert."
                )
            }
            try rejectUnused(flags, allowing: [])
            return .confirm(button)
        default:
            throw MacUIError.invalidQuery("unknown xcode command \"\(name)\"")
        }
    }

    private static func navigator(_ raw: String) throws -> XcodeNavigator {
        guard let value = XcodeNavigator(rawValue: raw.lowercased()) else {
            throw MacUIError.invalidQuery("unknown navigator \"\(raw)\". Expected report, issue, or test.")
        }
        return value
    }

    private static func untilFailureCount(_ raw: String?) throws -> Int? {
        guard let raw else { return nil }
        guard let value = Int(raw), value >= 1 else {
            throw MacUIError.invalidQuery("--until-failure expects an integer >= 1")
        }
        return value
    }

    private static func selection(_ rest: [String], _ flags: [String: String], label: String) throws -> String {
        if flags["select"] != nil && !rest.isEmpty {
            throw MacUIError.invalidQuery("pass the \(label) either as an argument or with --select")
        }
        guard rest.count <= 1 else {
            throw MacUIError.invalidQuery("usage: macui xcode \(label) --select <name>")
        }
        guard let name = flags["select"] ?? rest.first, !name.isEmpty else {
            throw MacUIError.invalidQuery("usage: macui xcode \(label) --select <name>")
        }
        try rejectChevron(name, label)
        return name
    }

    private static func optionalName(_ flags: [String: String], _ key: String) throws -> String? {
        guard let value = flags[key] else { return nil }
        if value.isEmpty {
            throw MacUIError.invalidQuery("--\(key) needs a value")
        }
        try rejectChevron(value, "--\(key)")
        return value
    }

    private static func rejectChevron(_ value: String, _ label: String) throws {
        if value.contains(">") {
            throw MacUIError.invalidQuery("\(label) cannot contain '>'")
        }
    }

    private static func rejectExtra(_ rest: [String]) throws {
        if !rest.isEmpty {
            throw MacUIError.invalidQuery("unexpected arguments: \(rest.joined(separator: " "))")
        }
    }

    private static func rejectUnused(_ flags: [String: String], allowing: Set<String>) throws {
        if let name = flags.keys.filter({ !allowing.contains($0) }).sorted().first {
            throw MacUIError.invalidQuery("--\(name) is not valid for this xcode command")
        }
    }
}
