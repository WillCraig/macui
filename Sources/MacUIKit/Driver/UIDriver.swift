import Foundation

/// Drives a backend. The only safety decisions are the `SafetyGuard.enforce`
/// calls below, one per mutating action, after the target has been read and
/// before the backend is asked to change anything. `session` only copies the
/// stored Xcode MCP decision into the context those calls already evaluate.
public struct UIDriver: Sendable {
    private let backend: any AXBackend
    private let session: SafetySession

    public init(backend: any AXBackend, session: SafetySession = .standard) {
        self.backend = backend
        self.session = session
    }

    public func applications() async throws -> [AppInfo] {
        try await backend.guiApplications()
    }

    public func tree(app: String, depth: Int?) async throws -> ElementSnapshot {
        let resolved = try await backend.resolveApplication(app)
        let limit = try depthLimit(depth, defaultDepth: MacUIDefaults.treeDepth)
        return try await inspectedTree(app: resolved, depth: limit)
    }

    public func find(app: String, selector: ElementSelector) async throws -> [ElementSnapshot] {
        let resolved = try await backend.resolveApplication(app)
        let snapshot = try await inspectedTree(app: resolved, depth: MacUIDefaults.actionSearchDepth)
        return QueryMatcher.matches(in: snapshot, selector: selector)
    }

    public func press(app: String, selector: ElementSelector) async throws -> ElementSnapshot {
        let prepared = try await prepareTarget(.press, app: app, selector: selector)
        // Safety call site: press
        try SafetyGuard.enforce(session.applied(to: prepared.context))
        if let failure = prepared.failure { throw failure }
        guard let element = prepared.element else {
            throw MacUIError.backend("press had no element")
        }
        guard element.enabled else { throw MacUIError.disabled(path: element.path) }
        try await backend.press(app: prepared.app, path: try ElementPath.parse(element.path))
        return element
    }

    public func setValue(app: String, selector: ElementSelector, value: String) async throws -> ElementSnapshot {
        let prepared = try await prepareTarget(.setValue, app: app, selector: selector)
        // Safety call site: set-value
        try SafetyGuard.enforce(session.applied(to: prepared.context))
        if let failure = prepared.failure { throw failure }
        guard let element = prepared.element else {
            throw MacUIError.backend("set-value had no element")
        }
        guard element.enabled else { throw MacUIError.disabled(path: element.path) }
        try await backend.setValue(app: prepared.app, path: try ElementPath.parse(element.path), value: value)
        return element
    }

    public func focus(app: String, selector: ElementSelector) async throws -> ElementSnapshot {
        let prepared = try await prepareTarget(.focus, app: app, selector: selector)
        // Safety call site: focus
        try SafetyGuard.enforce(session.applied(to: prepared.context))
        if let failure = prepared.failure { throw failure }
        guard let element = prepared.element else {
            throw MacUIError.backend("focus had no element")
        }
        guard element.enabled else { throw MacUIError.disabled(path: element.path) }
        try await backend.focus(app: prepared.app, path: try ElementPath.parse(element.path))
        return element
    }

    public func menu(app: String, items: [String]) async throws {
        if items.isEmpty { throw MacUIError.invalidMenu("empty menu path") }
        let prepared = try await prepareAppAction(.menu, app: app) { tree, resolved in
            menuContext(tree: tree, app: resolved, items: items)
        }
        // Safety call site: menu
        try SafetyGuard.enforce(session.applied(to: prepared.context))
        if let failure = prepared.failure { throw failure }
        try await backend.menu(app: prepared.app, items: items)
    }

    public func key(app: String, combo: KeyCombo) async throws {
        let prepared = try await prepareAppAction(.key, app: app) { tree, resolved in
            keyContext(tree: tree, app: resolved)
        }
        // Safety call site: key
        try SafetyGuard.enforce(session.applied(to: prepared.context))
        if let failure = prepared.failure { throw failure }
        try await backend.key(app: prepared.app, combo: combo)
    }

    public func wait(app: String, selector: ElementSelector, timeout: Double) async throws -> ElementSnapshot {
        if timeout < 0 {
            throw MacUIError.invalidQuery("timeout must be >= 0")
        }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(timeout))
        while true {
            let matches = try await find(app: app, selector: selector)
            if let hit = matches.first(where: \.enabled) {
                return hit
            }
            if clock.now >= deadline {
                throw MacUIError.timeout(selector: selector.description, seconds: timeout)
            }
            try await Task.sleep(nanoseconds: MacUIDefaults.waitPollNanoseconds)
        }
    }

    public func screenshot(_ request: ScreenshotRequest) async throws -> ScreenshotResult {
        var markers: [OverlayMarker] = []
        var truncated = false
        var region: ElementFrame?
        if request.overlay {
            guard let appName = request.app else {
                throw MacUIError.invalidQuery("--overlay requires --app so element frames can be read")
            }
            let snapshot = try await tree(app: appName, depth: MacUIDefaults.actionSearchDepth)
            let listed = OverlayGeometry.markers(in: snapshot, limit: MacUIDefaults.maxOverlayMarkers)
            markers = listed.markers
            truncated = listed.truncated
            if let window = request.window {
                region = OverlayGeometry.windowFrame(in: snapshot, title: window)
            }
        }
        var result = try await backend.screenshot(request, markers: markers, region: region)
        result.overlayTruncated = truncated || result.overlayTruncated
        return result
    }

    public func permissions() async -> PermissionReport {
        await backend.permissionReport()
    }

    // MARK: - Preparation
    //
    // These functions only read. They do not call `SafetyGuard.enforce`.

    private struct Prepared {
        var app: AppInfo
        var context: SafetyContext
        var element: ElementSnapshot?
        var failure: MacUIError?
    }

    private func prepareTarget(
        _ action: MutatingAction,
        app query: String,
        selector: ElementSelector
    ) async throws -> Prepared {
        let app = try await backend.resolveApplication(query)
        do {
            let snapshot = try await inspectedTree(app: app, depth: MacUIDefaults.actionSearchDepth)
            let hits = QueryMatcher.matches(in: snapshot, selector: selector)
            if hits.isEmpty {
                return Prepared(
                    app: app,
                    context: processContext(app, action: action),
                    element: nil,
                    failure: .elementNotFound(selector.description)
                )
            }
            if hits.count > 1 {
                return Prepared(
                    app: app,
                    context: processContext(app, action: action),
                    element: nil,
                    failure: .ambiguousMatch(count: hits.count, selector: selector.description)
                )
            }
            let element = hits[0]
            return Prepared(
                app: app,
                context: element.safetyContext(action: action),
                element: element,
                failure: nil
            )
        } catch let error as MacUIError {
            return Prepared(app: app, context: processContext(app, action: action), element: nil, failure: error)
        } catch {
            return Prepared(
                app: app,
                context: processContext(app, action: action),
                element: nil,
                failure: .backend(String(describing: error))
            )
        }
    }

    private func prepareAppAction(
        _ action: MutatingAction,
        app query: String,
        context: (ElementSnapshot, AppInfo) -> SafetyContext
    ) async throws -> Prepared {
        let app = try await backend.resolveApplication(query)
        do {
            let snapshot = try await inspectedTree(app: app, depth: MacUIDefaults.actionSearchDepth)
            return Prepared(app: app, context: context(snapshot, app), element: nil, failure: nil)
        } catch let error as MacUIError {
            return Prepared(app: app, context: processContext(app, action: action), element: nil, failure: error)
        } catch {
            return Prepared(
                app: app,
                context: processContext(app, action: action),
                element: nil,
                failure: .backend(String(describing: error))
            )
        }
    }

    private func inspectedTree(app: AppInfo, depth: Int) async throws -> ElementSnapshot {
        let raw = try await backend.rawTree(app: app, maxDepth: depth, maxNodes: MacUIDefaults.maxNodes)
        let built = TreeBuilder.build(raw: raw, app: app, maxDepth: depth, maxNodes: MacUIDefaults.maxNodes)
        return SafetyGuard.redact(built)
    }

    private func processContext(_ app: AppInfo, action: MutatingAction) -> SafetyContext {
        SafetyContext(
            action: action,
            appName: app.name,
            bundleIdentifier: app.bundleIdentifier,
            processName: app.processName,
            role: "AXApplication",
            containerKind: .none,
            containerText: "",
            windowTitle: nil,
            targetIsSecureTextField: false
        )
    }

    private func keyContext(tree: ElementSnapshot, app: AppInfo) -> SafetyContext {
        let focused = QueryMatcher.firstFocused(in: tree) ?? tree
        var context = focused.safetyContext(action: .key)
        context.otherDialogTexts = TreeInspection.dialogTexts(in: tree)
        context.otherWindowTitles = TreeInspection.windowTitles(in: tree)
        if context.appName.isEmpty {
            context.appName = app.name
        }
        return context
    }

    private func menuContext(tree: ElementSnapshot, app: AppInfo, items: [String]) -> SafetyContext {
        let titles = TreeInspection.windowTitles(in: tree)
        return SafetyContext(
            action: .menu,
            appName: app.name,
            bundleIdentifier: app.bundleIdentifier,
            processName: app.processName,
            role: "AXMenuItem",
            title: items.last,
            containerKind: .menu,
            containerText: items.joined(separator: "\n"),
            otherDialogTexts: TreeInspection.dialogTexts(in: tree),
            windowTitle: titles.first,
            otherWindowTitles: titles,
            targetIsSecureTextField: false
        )
    }

    private func depthLimit(_ depth: Int?, defaultDepth: Int) throws -> Int {
        let limit = depth ?? defaultDepth
        if limit < 0 {
            throw MacUIError.invalidQuery("depth must be >= 0")
        }
        return limit
    }
}
