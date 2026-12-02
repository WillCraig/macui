import Foundation

/// Drives one Xcode command through `ScriptRunner` and `UIDriver`.
/// Menu and press steps stop on the first failure. Result rows are read after that.
public struct XcodeRunner: Sendable {
    private let driver: UIDriver

    public init(driver: UIDriver) {
        self.driver = driver
    }

    public func run(_ action: XcodeAction) async -> XcodeRunResult {
        let trace = Trace()
        do {
            return try await perform(action, trace: trace)
        } catch let failure as ScriptFailure {
            return scriptFailure(failure, command: action.commandName)
        } catch {
            return errorResult(error, command: action.commandName, steps: trace.lines)
        }
    }

    private func perform(_ action: XcodeAction, trace: Trace) async throws -> XcodeRunResult {
        switch action {
        case .scheme(let name):
            let steps = try await schemeSteps(name)
            try await checked(steps, trace: trace)
            return success("scheme", "Selected scheme \(name).", trace: trace)
        case .destination(let name):
            let steps = try await destinationSteps(name)
            try await checked(steps, trace: trace)
            return success("destination", "Selected destination \(name).", trace: trace)
        case .simulatorList:
            let popup = try await require(XcodeSurface.destinationPopupQueries)
            let devices = XcodeResultReader.simulatorNames(in: popup)
            return XcodeRunResult(
                ok: true,
                command: "simulator",
                summary: "\(devices.count) simulators.",
                exitCode: 0,
                devices: devices,
                steps: trace.lines
            )
        case .simulatorSelect(let name):
            let popup = try await require(XcodeSurface.destinationPopupQueries)
            let devices = XcodeResultReader.simulatorNames(in: popup)
            guard let canonical = devices.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else {
                throw MacUIError.elementNotFound("no simulator named \"\(name)\"")
            }
            try await checked(
                [press(popup), menu(XcodeSurface.menu(["Product", "Destination", canonical]))],
                trace: trace
            )
            return XcodeRunResult(
                ok: true,
                command: "simulator",
                summary: "Selected \(canonical).",
                exitCode: 0,
                devices: devices,
                steps: trace.lines
            )
        case .build(let scheme, let destination):
            return try await productThenRead(
                menuItem: "Build",
                scheme: scheme,
                destination: destination,
                command: "build",
                listIdentifier: XcodeSurface.reportListIdentifier,
                navigator: "report",
                containing: "build",
                emptySummary: "The report navigator has no build row.",
                trace: trace
            )
        case .run(let scheme, let destination):
            var steps = try await schemeSteps(scheme)
            steps += try await destinationSteps(destination)
            steps.append(menu(XcodeSurface.menu(["Product", "Run"])))
            try await checked(steps, trace: trace)
            return success("run", "Product > Run.", trace: trace)
        case .test(let scheme, let destination, let onlyTesting, let untilFailure):
            if let onlyTesting {
                return try await runNamedTest(
                    scheme: scheme,
                    destination: destination,
                    onlyTesting: onlyTesting,
                    untilFailure: untilFailure,
                    trace: trace
                )
            }
            return try await productThenRead(
                menuItem: "Test",
                scheme: scheme,
                destination: destination,
                command: "test",
                listIdentifier: XcodeSurface.reportListIdentifier,
                navigator: "report",
                containing: "test",
                emptySummary: "The report navigator has no test row.",
                trace: trace
            )
        case .stop:
            try await checked([menu(XcodeSurface.menu(["Product", "Stop"]))], trace: trace)
            return success("stop", "Product > Stop.", trace: trace)
        case .product(let item, let scheme, let destination):
            var steps = try await schemeSteps(scheme)
            steps += try await destinationSteps(destination)
            steps.append(menu(XcodeSurface.menu(["Product", item])))
            try await checked(steps, trace: trace)
            return success("product", "Product > \(item).", trace: trace)
        case .results(let navigator):
            let queries = navigatorQueries(navigator)
            let button = try await require(queries)
            try await checked([press(button)], trace: trace)
            let results = XcodeResultReader.read(
                root: try await snapshot(),
                listIdentifier: listIdentifier(navigator),
                navigator: navigator.rawValue
            )
            let code = XcodeResultReader.exitCode(for: results, requireRows: false)
            return XcodeRunResult(
                ok: code == 0,
                command: "results",
                summary: "\(results.items.count) rows, \(results.failureCount) failures, \(results.warningCount) warnings.",
                exitCode: code,
                results: results,
                steps: trace.lines
            )
        case .signing(let team):
            let tab = try await require(XcodeSurface.signingTabQueries)
            try await checked([press(tab)], trace: trace)
            if let team {
                let popup = try await require(XcodeSurface.signingTeamPopupQueries)
                try await checked([press(popup)], trace: trace)
                let item = try await require(XcodeSurface.teamItemQueries(team))
                try await checked([press(item)], trace: trace)
            }
            let texts = XcodeResultReader.texts(
                in: try await snapshot(),
                identifier: XcodeSurface.signingSectionIdentifier
            )
            let summary = team.map { "Selected team \($0)." } ?? "Showed Signing & Capabilities."
            return XcodeRunResult(
                ok: true,
                command: "signing",
                summary: summary,
                exitCode: 0,
                texts: texts,
                steps: trace.lines
            )
        case .settings(let tab):
            try await checked([menu(XcodeSurface.settingsMenu)], trace: trace)
            let button = try await require(XcodeSurface.settingsTabQueries(tab))
            try await checked([press(button)], trace: trace)
            let texts = XcodeResultReader.texts(
                in: try await snapshot(),
                identifier: XcodeSurface.settingsContentIdentifier
            )
            return XcodeRunResult(
                ok: true,
                command: "settings",
                summary: "Opened Settings \(tab.rawValue).",
                exitCode: 0,
                texts: texts,
                steps: trace.lines
            )
        case .organizer(let organizerAction, let scheme):
            switch organizerAction {
            case .archive:
                var steps = try await schemeSteps(scheme)
                steps.append(menu(XcodeSurface.menu(["Product", "Archive"])))
                steps.append(menu(XcodeSurface.organizerMenu))
                try await checked(steps, trace: trace)
                let tab = try await require(XcodeSurface.archivesTabQueries)
                try await checked([press(tab)], trace: trace)
                return success("organizer", "Archived and opened Organizer.", trace: trace)
            case .distribute:
                try await openOrganizerButton(XcodeSurface.distributeQueries, trace: trace)
                return success("organizer", "Pressed Distribute App.", trace: trace)
            case .notarize:
                try await openOrganizerButton(XcodeSurface.notarizeQueries, trace: trace)
                return success("organizer", "Pressed Notarize.", trace: trace)
            }
        case .confirm(let button):
            let element = try await require(XcodeSurface.confirmQueries(button))
            try await checked([press(element)], trace: trace)
            return success("confirm", "Pressed \(button.title).", trace: trace)
        }
    }

    private func productThenRead(
        menuItem: String,
        scheme: String?,
        destination: String?,
        command: String,
        listIdentifier: String,
        navigator: String,
        containing: String,
        emptySummary: String,
        trace: Trace
    ) async throws -> XcodeRunResult {
        var steps = try await schemeSteps(scheme)
        steps += try await destinationSteps(destination)
        steps.append(menu(XcodeSurface.menu(["Product", menuItem])))
        let reportButton = try await require(XcodeSurface.reportNavigatorQueries)
        steps.append(press(reportButton))
        try await checked(steps, trace: trace)
        let results = XcodeResultReader.read(
            root: try await snapshot(),
            listIdentifier: listIdentifier,
            navigator: navigator,
            containing: containing
        )
        let code = XcodeResultReader.exitCode(for: results, requireRows: true)
        let summary: String
        if code == 0 {
            summary = "\(menuItem) succeeded."
        } else if code == 4 {
            summary = "\(menuItem) reported \(results.failureCount) failure(s)."
        } else {
            summary = emptySummary
        }
        return XcodeRunResult(
            ok: code == 0,
            command: command,
            summary: summary,
            exitCode: code,
            results: results,
            steps: trace.lines
        )
    }

    private func runNamedTest(
        scheme: String?,
        destination: String?,
        onlyTesting: String,
        untilFailure: Int?,
        trace: Trace
    ) async throws -> XcodeRunResult {
        let testName = try XcodeTestName.lastComponent(onlyTesting)
        var steps = try await schemeSteps(scheme)
        steps += try await destinationSteps(destination)
        let navigator = try await require(XcodeSurface.testNavigatorQueries)
        steps.append(press(navigator))
        try await checked(steps, trace: trace)
        let limit = untilFailure ?? 1
        var attempts = 0
        var last = XcodeResultReport(navigator: "test", items: [], failureCount: 0, warningCount: 0)
        for _ in 1...limit {
            let button = try runButton(named: testName, in: try await snapshot())
            try await checked([press(button)], trace: trace)
            attempts += 1
            last = XcodeResultReader.read(
                root: try await snapshot(),
                listIdentifier: XcodeSurface.testListIdentifier,
                navigator: "test"
            ).matchingTitle(testName)
            if last.items.isEmpty {
                throw MacUIError.elementNotFound("test result for \(testName)")
            }
            if last.failureCount > 0 {
                let summary = untilFailure == nil
                    ? "Test \(testName) failed."
                    : "Test \(testName) failed on attempt \(attempts)."
                return XcodeRunResult(
                    ok: false,
                    command: "test",
                    summary: summary,
                    exitCode: 4,
                    attempts: untilFailure == nil ? nil : attempts,
                    results: last,
                    steps: trace.lines
                )
            }
        }
        let summary = untilFailure == nil
            ? "Test \(testName) passed."
            : "Test \(testName) passed \(attempts) attempts."
        return XcodeRunResult(
            ok: true,
            command: "test",
            summary: summary,
            exitCode: 0,
            attempts: untilFailure == nil ? nil : attempts,
            results: last,
            steps: trace.lines
        )
    }

    private func openOrganizerButton(_ queries: [String], trace: Trace) async throws {
        try await checked([menu(XcodeSurface.organizerMenu)], trace: trace)
        let archives = try await require(XcodeSurface.archivesTabQueries)
        try await checked([press(archives)], trace: trace)
        let button = try await require(queries)
        try await checked([press(button)], trace: trace)
    }

    private func schemeSteps(_ name: String?) async throws -> [AutomationStep] {
        guard let name else { return [] }
        let popup = try await require(XcodeSurface.schemePopupQueries)
        return [press(popup), menu(XcodeSurface.menu(["Product", "Scheme", name]))]
    }

    private func destinationSteps(_ name: String?) async throws -> [AutomationStep] {
        guard let name else { return [] }
        let popup = try await require(XcodeSurface.destinationPopupQueries)
        return [press(popup), menu(XcodeSurface.menu(["Product", "Destination", name]))]
    }

    private func navigatorQueries(_ navigator: XcodeNavigator) -> [String] {
        switch navigator {
        case .report:
            XcodeSurface.reportNavigatorQueries
        case .issue:
            XcodeSurface.issueNavigatorQueries
        case .test:
            XcodeSurface.testNavigatorQueries
        }
    }

    private func listIdentifier(_ navigator: XcodeNavigator) -> String {
        switch navigator {
        case .report:
            XcodeSurface.reportListIdentifier
        case .issue:
            XcodeSurface.issueListIdentifier
        case .test:
            XcodeSurface.testListIdentifier
        }
    }

    private func runButton(named testName: String, in root: ElementSnapshot) throws -> ElementSnapshot {
        switch XcodeQuery.runButton(in: root, testName: testName) {
        case .one(let element):
            return element
        case .missing:
            throw MacUIError.elementNotFound("run button for \(testName)")
        case .ambiguous(_, let count):
            throw MacUIError.ambiguousMatch(count: count, selector: "run \(testName)")
        }
    }

    private func require(_ queries: [String]) async throws -> ElementSnapshot {
        if let found = try await lookup(queries) {
            return found
        }
        guard let primary = queries.first else {
            throw MacUIError.elementNotFound("empty query list")
        }
        _ = try await driver.wait(
            app: XcodeSurface.bundleIdentifier,
            selector: try ElementSelector.parse(primary),
            timeout: MacUIDefaults.waitTimeoutSeconds
        )
        if let found = try await lookup(queries) {
            return found
        }
        throw MacUIError.elementNotFound(queries.joined(separator: " | "))
    }

    private func lookup(_ queries: [String]) async throws -> ElementSnapshot? {
        switch XcodeQuery.resolve(in: try await snapshot(), queries: queries) {
        case .one(let element):
            return element
        case .missing:
            return nil
        case .ambiguous(let query, let count):
            throw MacUIError.ambiguousMatch(count: count, selector: query)
        }
    }

    private func snapshot() async throws -> ElementSnapshot {
        try await driver.tree(app: XcodeSurface.bundleIdentifier, depth: nil)
    }

    private func checked(_ steps: [AutomationStep], trace: Trace) async throws {
        let report = await ScriptRunner().run(
            AutomationScript(name: "xcode", steps: steps),
            driver: driver
        )
        trace.lines.append(contentsOf: report.steps.map(\.summary))
        if !report.ok {
            throw ScriptFailure(report: report, trace: trace.lines)
        }
    }

    private func press(_ element: ElementSnapshot) -> AutomationStep {
        AutomationStep(action: .press, app: XcodeSurface.bundleIdentifier, query: element.path)
    }

    private func menu(_ path: String) -> AutomationStep {
        AutomationStep(action: .menu, app: XcodeSurface.bundleIdentifier, menu: path)
    }

    private func success(_ command: String, _ summary: String, trace: Trace) -> XcodeRunResult {
        XcodeRunResult(ok: true, command: command, summary: summary, exitCode: 0, steps: trace.lines)
    }

    private func scriptFailure(_ failure: ScriptFailure, command: String) -> XcodeRunResult {
        let blocked = failure.report.exitCode == SafetyBlockedError.exitCode
        return XcodeRunResult(
            ok: false,
            command: command,
            summary: failure.report.error ?? "xcode step failed",
            exitCode: failure.report.exitCode,
            blocked: blocked,
            rule: failure.report.steps.last(where: { $0.rule != nil })?.rule,
            steps: failure.trace
        )
    }

    private func errorResult(_ error: Error, command: String, steps: [String]) -> XcodeRunResult {
        let message = (error as? MacUIError)?.description ?? String(describing: error)
        return XcodeRunResult(ok: false, command: command, summary: message, exitCode: 1, steps: steps)
    }
}

private struct ScriptFailure: Error, Sendable {
    var report: ScriptReport
    var trace: [String]
}

private final class Trace: @unchecked Sendable {
    var lines: [String] = []
}
