import Foundation

public enum ScriptAction: String, Codable, Sendable, CaseIterable {
    case apps
    case tree
    case find
    case press
    case set
    case setValue = "set-value"
    case focus
    case menu
    case key
    case wait
    case screenshot

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let value = ScriptAction(rawValue: raw) else {
            let known = ScriptAction.allCases.map(\.rawValue).joined(separator: ", ")
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "unknown action \"\(raw)\". Expected one of: \(known)"
            )
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public struct AutomationStep: Codable, Equatable, Sendable {
    public var action: ScriptAction
    public var app: String?
    public var query: String?
    public var value: String?
    public var timeout: Double?
    public var output: String?
    public var overlay: Bool?
    public var depth: Int?
    public var menu: String?
    public var keys: String?
    public var window: String?

    public init(
        action: ScriptAction,
        app: String? = nil,
        query: String? = nil,
        value: String? = nil,
        timeout: Double? = nil,
        output: String? = nil,
        overlay: Bool? = nil,
        depth: Int? = nil,
        menu: String? = nil,
        keys: String? = nil,
        window: String? = nil
    ) {
        self.action = action
        self.app = app
        self.query = query
        self.value = value
        self.timeout = timeout
        self.output = output
        self.overlay = overlay
        self.depth = depth
        self.menu = menu
        self.keys = keys
        self.window = window
    }
}

public struct AutomationScript: Codable, Equatable, Sendable {
    public var name: String?
    public var steps: [AutomationStep]

    public init(name: String? = nil, steps: [AutomationStep]) {
        self.name = name
        self.steps = steps
    }

    public static func load(from data: Data) throws -> AutomationScript {
        do {
            let script = try JSONDecoder().decode(AutomationScript.self, from: data)
            if script.steps.isEmpty {
                throw MacUIError.invalidScript("script has no steps")
            }
            return script
        } catch let error as MacUIError {
            throw error
        } catch {
            throw MacUIError.invalidScript(String(describing: error))
        }
    }
}

public struct ScriptStepReport: Codable, Equatable, Sendable {
    public var index: Int
    public var action: String
    public var ok: Bool
    public var summary: String
    public var rule: String?
    public var paths: [String]

    public init(index: Int, action: String, ok: Bool, summary: String, rule: String?, paths: [String]) {
        self.index = index
        self.action = action
        self.ok = ok
        self.summary = summary
        self.rule = rule
        self.paths = paths
    }
}

public struct ScriptReport: Codable, Equatable, Sendable {
    public var ok: Bool
    public var name: String?
    public var stoppedAt: Int?
    public var exitCode: Int32
    public var error: String?
    public var steps: [ScriptStepReport]

    public init(
        ok: Bool,
        name: String?,
        stoppedAt: Int?,
        exitCode: Int32,
        error: String?,
        steps: [ScriptStepReport]
    ) {
        self.ok = ok
        self.name = name
        self.stoppedAt = stoppedAt
        self.exitCode = exitCode
        self.error = error
        self.steps = steps
    }
}

public struct ScriptRunner: Sendable {
    public init() {}

    /// Runs steps in order. The first failure stops the script. Later steps are not run.
    /// Mutating steps go through `UIDriver`, which calls `SafetyGuard.enforce`.
    public func run(_ script: AutomationScript, driver: UIDriver) async -> ScriptReport {
        var reports: [ScriptStepReport] = []
        for (index, step) in script.steps.enumerated() {
            do {
                let summary = try await perform(step, driver: driver)
                reports.append(
                    ScriptStepReport(
                        index: index,
                        action: step.action.rawValue,
                        ok: true,
                        summary: summary.text,
                        rule: nil,
                        paths: summary.paths
                    )
                )
            } catch let error as SafetyBlockedError {
                reports.append(
                    ScriptStepReport(
                        index: index,
                        action: step.action.rawValue,
                        ok: false,
                        summary: error.message,
                        rule: error.rule.rawValue,
                        paths: []
                    )
                )
                return ScriptReport(
                    ok: false,
                    name: script.name,
                    stoppedAt: index,
                    exitCode: SafetyBlockedError.exitCode,
                    error: error.message,
                    steps: reports
                )
            } catch {
                let message = (error as? MacUIError)?.description ?? String(describing: error)
                reports.append(
                    ScriptStepReport(
                        index: index,
                        action: step.action.rawValue,
                        ok: false,
                        summary: message,
                        rule: nil,
                        paths: []
                    )
                )
                return ScriptReport(
                    ok: false,
                    name: script.name,
                    stoppedAt: index,
                    exitCode: 1,
                    error: message,
                    steps: reports
                )
            }
        }
        return ScriptReport(
            ok: true,
            name: script.name,
            stoppedAt: nil,
            exitCode: 0,
            error: nil,
            steps: reports
        )
    }

    private struct StepSummary {
        var text: String
        var paths: [String]
    }

    private func perform(_ step: AutomationStep, driver: UIDriver) async throws -> StepSummary {
        switch step.action {
        case .apps:
            let apps = try await driver.applications()
            return StepSummary(text: "\(apps.count) apps", paths: apps.map(\.name))
        case .tree:
            let app = try requiredApp(step)
            let snapshot = try await driver.tree(app: app, depth: step.depth)
            return StepSummary(text: snapshot.path, paths: [snapshot.path])
        case .find:
            let app = try requiredApp(step)
            let selector = try requiredSelector(step)
            let matches = try await driver.find(app: app, selector: selector)
            return StepSummary(text: "\(matches.count) matches", paths: matches.map(\.path))
        case .press:
            let app = try requiredApp(step)
            let selector = try requiredSelector(step)
            let element = try await driver.press(app: app, selector: selector)
            return StepSummary(text: "pressed \(element.path)", paths: [element.path])
        case .set, .setValue:
            let app = try requiredApp(step)
            let selector = try requiredSelector(step)
            guard let value = step.value else {
                throw MacUIError.invalidScript("set-value requires value")
            }
            let element = try await driver.setValue(app: app, selector: selector, value: value)
            return StepSummary(text: "set \(element.path)", paths: [element.path])
        case .focus:
            let app = try requiredApp(step)
            let selector = try requiredSelector(step)
            let element = try await driver.focus(app: app, selector: selector)
            return StepSummary(text: "focused \(element.path)", paths: [element.path])
        case .menu:
            let app = try requiredApp(step)
            guard let menu = step.menu else {
                throw MacUIError.invalidScript("menu requires menu")
            }
            let items = try MenuPath.parse(menu)
            try await driver.menu(app: app, items: items)
            return StepSummary(text: "menu \(items.joined(separator: " > "))", paths: [])
        case .key:
            let app = try requiredApp(step)
            guard let keys = step.keys else {
                throw MacUIError.invalidScript("key requires keys")
            }
            let combo = try KeyCombo.parse(keys)
            try await driver.key(app: app, combo: combo)
            return StepSummary(text: "key \(combo.canonical)", paths: [])
        case .wait:
            let app = try requiredApp(step)
            let selector = try requiredSelector(step)
            let timeout = step.timeout ?? MacUIDefaults.waitTimeoutSeconds
            let element = try await driver.wait(app: app, selector: selector, timeout: timeout)
            return StepSummary(text: "found \(element.path)", paths: [element.path])
        case .screenshot:
            let output = step.output ?? "macui-screenshot.png"
            let request = ScreenshotRequest(
                app: step.app,
                window: step.window,
                outputPath: output,
                overlay: step.overlay ?? false
            )
            let result = try await driver.screenshot(request)
            return StepSummary(
                text: "wrote \(result.outputPath) via \(result.captureBackend)",
                paths: result.overlay.map(\.path)
            )
        }
    }

    private func requiredApp(_ step: AutomationStep) throws -> String {
        guard let app = step.app, !app.isEmpty else {
            throw MacUIError.invalidScript("\(step.action.rawValue) requires app")
        }
        return app
    }

    private func requiredSelector(_ step: AutomationStep) throws -> ElementSelector {
        guard let query = step.query, !query.isEmpty else {
            throw MacUIError.invalidScript("\(step.action.rawValue) requires query")
        }
        return try ElementSelector.parse(query)
    }
}
