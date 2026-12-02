import Foundation

public protocol AXBackend: Sendable {
    func guiApplications() async throws -> [AppInfo]
    func resolveApplication(_ query: String) async throws -> AppInfo
    func rawTree(app: AppInfo, maxDepth: Int, maxNodes: Int) async throws -> RawElement
    func press(app: AppInfo, path: ElementPath) async throws
    func setValue(app: AppInfo, path: ElementPath, value: String) async throws
    func focus(app: AppInfo, path: ElementPath) async throws
    func menu(app: AppInfo, items: [String]) async throws
    func key(app: AppInfo, combo: KeyCombo) async throws
    func screenshot(
        _ request: ScreenshotRequest,
        markers: [OverlayMarker],
        region: ElementFrame?
    ) async throws -> ScreenshotResult
    func permissionReport() async -> PermissionReport
}

public enum MockEvent: Equatable, Sendable {
    case press(String)
    case setValue(path: String, value: String)
    case focus(String)
    case menu([String])
    case key(String)
    case screenshot(String)
}

public struct MockPressEffect: Equatable, Sendable {
    public var targetIdentifier: String
    public var value: String
    /// Each later press uses the next string, then stays on the last one.
    public var laterValues: [String]
    /// Removed from the mock tree after the value is applied.
    public var removeIdentifier: String?

    public init(
        targetIdentifier: String,
        value: String,
        laterValues: [String] = [],
        removeIdentifier: String? = nil
    ) {
        self.targetIdentifier = targetIdentifier
        self.value = value
        self.laterValues = laterValues
        self.removeIdentifier = removeIdentifier
    }
}

public struct MockFixture: Sendable {
    public var app: AppInfo
    public var root: RawElement
    /// Keyed by the identifier of the element that was pressed.
    public var effectsOnPress: [String: MockPressEffect]

    public init(app: AppInfo, root: RawElement, effectsOnPress: [String: MockPressEffect] = [:]) {
        self.app = app
        self.root = root
        self.effectsOnPress = effectsOnPress
    }
}

public actor MockAXBackend: AXBackend {
    private var fixtures: [MockFixture]
    private var events: [MockEvent] = []
    public var permission: PermissionReport

    public init(fixtures: [MockFixture], permission: PermissionReport? = nil) {
        self.fixtures = fixtures
        self.permission = permission ?? PermissionReport(
            accessibility: .granted,
            screenRecording: .granted,
            instructions: PermissionInstructions.text,
            promptsOrModifiesTCC: false,
            probe: "mock"
        )
    }

    public func recordedEvents() -> [MockEvent] {
        events
    }

    public func value(identifier: String) -> String? {
        for fixture in fixtures {
            if let node = TreeBuilder.findIdentifier(identifier, in: fixture.root) {
                return node.value
            }
        }
        return nil
    }

    public func guiApplications() async throws -> [AppInfo] {
        fixtures.map(\.app)
    }

    public func resolveApplication(_ query: String) async throws -> AppInfo {
        let wanted = query.lowercased()
        let matches = fixtures.map(\.app).filter { app in
            app.name.lowercased() == wanted
                || app.processName.lowercased() == wanted
                || app.bundleIdentifier?.lowercased() == wanted
        }
        if matches.isEmpty {
            throw MacUIError.appNotFound(query)
        }
        if matches.count > 1 {
            throw MacUIError.ambiguousApp(query, matches.count)
        }
        return matches[0]
    }

    public func rawTree(app: AppInfo, maxDepth: Int, maxNodes: Int) async throws -> RawElement {
        _ = maxDepth
        _ = maxNodes
        guard let fixture = fixture(app) else {
            throw MacUIError.appNotFound(app.name)
        }
        return fixture.root
    }

    public func press(app: AppInfo, path: ElementPath) async throws {
        guard let index = fixtureIndex(app) else {
            throw MacUIError.appNotFound(app.name)
        }
        let snapshot = TreeBuilder.build(raw: fixtures[index].root, app: app, maxDepth: MacUIDefaults.actionSearchDepth)
        let hits = QueryMatcher.matches(in: snapshot, selector: .path(path))
        guard let element = hits.first else {
            throw MacUIError.elementNotFound(path.canonical)
        }
        events.append(.press(path.canonical))
        if let identifier = element.identifier, var effect = fixtures[index].effectsOnPress[identifier] {
            if !effect.targetIdentifier.isEmpty {
                _ = TreeBuilder.setValue(
                    identifier: effect.targetIdentifier,
                    value: effect.value,
                    in: &fixtures[index].root
                )
            }
            if let removeIdentifier = effect.removeIdentifier {
                _ = TreeBuilder.remove(identifier: removeIdentifier, in: &fixtures[index].root)
            }
            if !effect.laterValues.isEmpty {
                effect.value = effect.laterValues.removeFirst()
            }
            fixtures[index].effectsOnPress[identifier] = effect
        }
    }

    public func setValue(app: AppInfo, path: ElementPath, value: String) async throws {
        guard let index = fixtureIndex(app) else {
            throw MacUIError.appNotFound(app.name)
        }
        let updated = TreeBuilder.update(raw: &fixtures[index].root, path: path) { node in
            node.value = value
        }
        guard updated else {
            throw MacUIError.elementNotFound(path.canonical)
        }
        events.append(.setValue(path: path.canonical, value: value))
    }

    public func focus(app: AppInfo, path: ElementPath) async throws {
        guard let index = fixtureIndex(app) else {
            throw MacUIError.appNotFound(app.name)
        }
        TreeBuilder.clearFocus(&fixtures[index].root)
        let updated = TreeBuilder.update(raw: &fixtures[index].root, path: path) { node in
            node.focused = true
        }
        guard updated else {
            throw MacUIError.elementNotFound(path.canonical)
        }
        events.append(.focus(path.canonical))
    }

    public func menu(app: AppInfo, items: [String]) async throws {
        _ = try await resolveApplication(app.name)
        events.append(.menu(items))
    }

    public func key(app: AppInfo, combo: KeyCombo) async throws {
        _ = try await resolveApplication(app.name)
        events.append(.key(combo.canonical))
    }

    public func screenshot(
        _ request: ScreenshotRequest,
        markers: [OverlayMarker],
        region: ElementFrame?
    ) async throws -> ScreenshotResult {
        _ = region
        let url = URL(fileURLWithPath: request.outputPath)
        let directory = url.deletingLastPathComponent().path
        if !directory.isEmpty && !FileManager.default.fileExists(atPath: directory) {
            throw MacUIError.backend("directory does not exist: \(directory)")
        }
        guard let png = Data(base64Encoded: Self.onePixelPNG) else {
            throw MacUIError.backend("internal PNG fixture is invalid")
        }
        do {
            try png.write(to: url)
        } catch {
            throw MacUIError.backend("could not write \(request.outputPath): \(error)")
        }
        events.append(.screenshot(request.outputPath))
        return ScreenshotResult(
            outputPath: request.outputPath,
            width: 1,
            height: 1,
            captureBackend: "mock",
            overlay: markers,
            overlayTruncated: false
        )
    }

    public func permissionReport() async -> PermissionReport {
        permission
    }

    private func fixtureIndex(_ app: AppInfo) -> Int? {
        fixtures.firstIndex { $0.app.pid == app.pid && $0.app.name == app.name }
    }

    private func fixture(_ app: AppInfo) -> MockFixture? {
        guard let index = fixtureIndex(app) else { return nil }
        return fixtures[index]
    }

    private static let onePixelPNG =
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
}
