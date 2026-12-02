#if os(macOS)
import AppKit
import ApplicationServices
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Accessibility and screenshot backend. It does not decide safety.
/// Snapshot construction drops secure values before anything is printed.
public struct LiveAXBackend: AXBackend {
    public init() {}

    public func guiApplications() async throws -> [AppInfo] {
        await MainActor.run {
            NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular }
                .map(Self.describe)
        }
    }

    public func resolveApplication(_ query: String) async throws -> AppInfo {
        try await MainActor.run {
            let apps = NSWorkspace.shared.runningApplications
            let matches = apps.filter { Self.matches($0, query: query) }
            let regular = matches.filter { $0.activationPolicy == .regular }
            let pool = regular.isEmpty ? matches : regular
            if pool.isEmpty {
                throw MacUIError.appNotFound(query)
            }
            if pool.count > 1 {
                throw MacUIError.ambiguousApp(query, pool.count)
            }
            return Self.describe(pool[0])
        }
    }

    public func rawTree(app: AppInfo, maxDepth: Int, maxNodes: Int) async throws -> RawElement {
        try AXTree.read(pid: app.pid, maxDepth: maxDepth, maxNodes: maxNodes)
    }

    public func press(app: AppInfo, path: ElementPath) async throws {
        try AXTree.withElement(pid: app.pid, path: path, maxDepth: MacUIDefaults.actionSearchDepth) { element in
            try AXTree.perform("AXPress", on: element)
        }
    }

    public func setValue(app: AppInfo, path: ElementPath, value: String) async throws {
        try AXTree.withElement(pid: app.pid, path: path, maxDepth: MacUIDefaults.actionSearchDepth) { element in
            try AXTree.set(attribute: "AXValue", value: value as CFString, on: element)
        }
    }

    public func focus(app: AppInfo, path: ElementPath) async throws {
        try AXTree.withElement(pid: app.pid, path: path, maxDepth: MacUIDefaults.actionSearchDepth) { element in
            try AXTree.set(attribute: "AXFocused", value: kCFBooleanTrue, on: element)
        }
    }

    public func menu(app: AppInfo, items: [String]) async throws {
        try AXTree.performMenu(pid: app.pid, items: items)
    }

    public func key(app: AppInfo, combo: KeyCombo) async throws {
        try KeyPoster.post(combo, pid: app.pid)
    }

    public func screenshot(
        _ request: ScreenshotRequest,
        markers: [OverlayMarker],
        region: ElementFrame?
    ) async throws -> ScreenshotResult {
        try await ScreenshotGrabber.capture(request, markers: markers, region: region)
    }

    public func permissionReport() async -> PermissionReport {
        PermissionProbe.report()
    }

    private static func describe(_ app: NSRunningApplication) -> AppInfo {
        let process = app.executableURL?.lastPathComponent ?? app.localizedName ?? "pid-\(app.processIdentifier)"
        return AppInfo(
            name: app.localizedName ?? process,
            bundleIdentifier: app.bundleIdentifier,
            pid: app.processIdentifier,
            processName: process
        )
    }

    private static func matches(_ app: NSRunningApplication, query: String) -> Bool {
        let wanted = query.lowercased()
        if app.localizedName?.lowercased() == wanted { return true }
        if app.bundleIdentifier?.lowercased() == wanted { return true }
        if app.executableURL?.lastPathComponent.lowercased() == wanted { return true }
        return false
    }
}

enum AXTree {
    static func read(pid: pid_t, maxDepth: Int, maxNodes: Int) throws -> RawElement {
        let application = AXUIElementCreateApplication(pid)
        var remaining = maxNodes
        return try node(application, depthRemaining: maxDepth, remaining: &remaining)
    }

    static func withElement(
        pid: pid_t,
        path: ElementPath,
        maxDepth: Int,
        _ body: (AXUIElement) throws -> Void
    ) throws {
        let application = AXUIElementCreateApplication(pid)
        let rootRole = stringAttribute(application, "AXRole") ?? "AXApplication"
        guard let first = path.segments.first, first.role == rootRole, first.index == 0 else {
            throw MacUIError.elementNotFound(path.canonical)
        }
        guard let element = find(application, segments: Array(path.segments.dropFirst()), depthRemaining: maxDepth) else {
            throw MacUIError.elementNotFound(path.canonical)
        }
        try body(element)
    }

    static func performMenu(pid: pid_t, items: [String]) throws {
        let application = AXUIElementCreateApplication(pid)
        guard let menuBar = elementAttribute(application, "AXMenuBar") else {
            throw MacUIError.backend("\(pid) has no menu bar. Accessibility permission may be off.")
        }
        var cursor = menuBar
        for (offset, title) in items.enumerated() {
            let children = childElements(cursor)
            guard let match = children.first(where: {
                MenuPath.normalizeTitle(stringAttribute($0, "AXTitle") ?? "") == MenuPath.normalizeTitle(title)
            }) else {
                throw MacUIError.elementNotFound(items.joined(separator: " > "))
            }
            if offset == items.count - 1 {
                if boolAttribute(match, "AXEnabled") == false {
                    throw MacUIError.disabled(path: items.joined(separator: " > "))
                }
                try perform("AXPress", on: match)
                return
            }
            let nested = childElements(match)
            if let menu = nested.first(where: { stringAttribute($0, "AXRole") == "AXMenu" }) {
                cursor = menu
            } else {
                cursor = match
            }
        }
    }

    static func perform(_ action: String, on element: AXUIElement) throws {
        let error = AXUIElementPerformAction(element, action as CFString)
        try check(error, action: action)
    }

    static func set(attribute: String, value: CFTypeRef, on element: AXUIElement) throws {
        let error = AXUIElementSetAttributeValue(element, attribute as CFString, value)
        try check(error, action: attribute)
    }

    private static func node(
        _ element: AXUIElement,
        depthRemaining: Int,
        remaining: inout Int
    ) throws -> RawElement {
        if remaining <= 0 {
            throw MacUIError.backend("accessibility tree exceeded \(MacUIDefaults.maxNodes) nodes")
        }
        remaining -= 1
        let role = stringAttribute(element, "AXRole") ?? "AXUnknown"
        let children = childElements(element)
        var rawChildren: [RawElement] = []
        var truncated = false
        if depthRemaining <= 0 {
            truncated = !children.isEmpty
        } else {
            for child in children {
                if remaining <= 0 {
                    truncated = true
                    break
                }
                rawChildren.append(try node(child, depthRemaining: depthRemaining - 1, remaining: &remaining))
            }
        }
        return RawElement(
            role: role,
            subrole: stringAttribute(element, "AXSubrole"),
            title: stringAttribute(element, "AXTitle"),
            label: stringAttribute(element, "AXDescription"),
            value: stringValue(element),
            identifier: stringAttribute(element, "AXIdentifier"),
            help: stringAttribute(element, "AXHelp"),
            enabled: boolAttribute(element, "AXEnabled") ?? true,
            focused: boolAttribute(element, "AXFocused") ?? false,
            frame: frame(element),
            secure: role == "AXSecureTextField",
            childrenTruncated: truncated,
            children: rawChildren
        )
    }

    private static func find(
        _ element: AXUIElement,
        segments: [ElementPath.Segment],
        depthRemaining: Int
    ) -> AXUIElement? {
        guard let next = segments.first else { return element }
        if depthRemaining <= 0 { return nil }
        var seen = 0
        for child in childElements(element) {
            let role = stringAttribute(child, "AXRole") ?? ""
            if role == next.role {
                if seen == next.index {
                    return find(child, segments: Array(segments.dropFirst()), depthRemaining: depthRemaining - 1)
                }
                seen += 1
            }
        }
        return nil
    }

    private static func check(_ error: AXError, action: String) throws {
        if error == .success { return }
        if error == .apiDisabled {
            throw MacUIError.backend(
                "Accessibility permission is not granted (\(action)). See `macui permissions`. macui will not prompt."
            )
        }
        throw MacUIError.backend("\(action) failed with AXError \(error.rawValue)")
    }

    private static func copyAttribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        guard error == .success else { return nil }
        return value
    }

    private static func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        copyAttribute(element, name) as? String
    }

    private static func boolAttribute(_ element: AXUIElement, _ name: String) -> Bool? {
        let value = copyAttribute(element, name)
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }

    private static func stringValue(_ element: AXUIElement) -> String? {
        guard let value = copyAttribute(element, "AXValue") else { return nil }
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        if let bool = value as? Bool { return bool ? "true" : "false" }
        return nil
    }

    private static func elementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = copyAttribute(element, name),
              CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return value as! AXUIElement
    }

    private static func childElements(_ element: AXUIElement) -> [AXUIElement] {
        copyAttribute(element, "AXChildren") as? [AXUIElement] ?? []
    }

    private static func frame(_ element: AXUIElement) -> ElementFrame {
        guard let value = copyAttribute(element, "AXFrame"),
              CFGetTypeID(value) == AXValueGetTypeID() else {
            return .zero
        }
        let axValue = value as! AXValue
        var rect = CGRect.zero
        guard AXValueGetValue(axValue, .cgRect, &rect) else { return .zero }
        return ElementFrame(
            x: rect.origin.x,
            y: rect.origin.y,
            width: rect.size.width,
            height: rect.size.height
        )
    }
}

enum KeyPoster {
    static func post(_ combo: KeyCombo, pid: pid_t) throws {
        let keyCode = try keyCode(for: combo.key)
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            throw MacUIError.backend("could not create a keyboard event")
        }
        let flags = eventFlags(combo.modifiers)
        down.flags = flags
        up.flags = flags
        down.postToPid(pid)
        up.postToPid(pid)
    }

    private static func eventFlags(_ modifiers: [KeyCombo.Modifier]) -> CGEventFlags {
        var flags: CGEventFlags = []
        for modifier in modifiers {
            switch modifier {
            case .command:
                flags.insert(.maskCommand)
            case .shift:
                flags.insert(.maskShift)
            case .option:
                flags.insert(.maskAlternate)
            case .control:
                flags.insert(.maskControl)
            case .function:
                flags.insert(.maskSecondaryFn)
            }
        }
        return flags
    }

    private static func keyCode(for key: KeyCombo.Key) throws -> CGKeyCode {
        switch key {
        case .character(let character):
            guard let code = ansiKeyCodes[character] else {
                throw MacUIError.invalidKey("unsupported key \"\(character)\"")
            }
            return code
        case .named(let named):
            switch named {
            case .return: return 0x24
            case .enter: return 0x4C
            case .tab: return 0x30
            case .escape: return 0x35
            case .space: return 0x31
            case .delete: return 0x33
            case .forwardDelete: return 0x75
            case .left: return 0x7B
            case .right: return 0x7C
            case .down: return 0x7D
            case .up: return 0x7E
            case .home: return 0x73
            case .end: return 0x77
            case .pageUp: return 0x74
            case .pageDown: return 0x79
            case .f1: return 0x7A
            case .f2: return 0x78
            case .f3: return 0x63
            case .f4: return 0x76
            case .f5: return 0x60
            case .f6: return 0x61
            case .f7: return 0x62
            case .f8: return 0x64
            case .f9: return 0x65
            case .f10: return 0x6D
            case .f11: return 0x67
            case .f12: return 0x6F
            }
        }
    }

    /// ANSI virtual key codes. These name physical keys, not glyphs produced with modifiers.
    private static let ansiKeyCodes: [Character: CGKeyCode] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05,
        "z": 0x06, "x": 0x07, "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C,
        "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10, "t": 0x11, "o": 0x1F,
        "u": 0x20, "i": 0x22, "p": 0x23, "l": 0x25, "j": 0x26, "k": 0x28,
        "n": 0x2D, "m": 0x2E,
        "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17,
        "9": 0x19, "7": 0x1A, "8": 0x1C, "0": 0x1D,
    ]
}

enum ScreenshotGrabber {
    struct Shot {
        var image: CGImage
        var origin: ElementFrame
        var backend: String
    }

    static func capture(
        _ request: ScreenshotRequest,
        markers: [OverlayMarker],
        region: ElementFrame?
    ) async throws -> ScreenshotResult {
        let shot: Shot
        do {
            shot = try await captureScreenCaptureKit(request)
        } catch {
            if let legacy = legacyCapture(request) {
                shot = legacy
            } else {
                throw MacUIError.backend(
                    "screenshot failed (\(error.localizedDescription)). Grant Screen Recording in System Settings. macui does not request it."
                )
            }
        }
        let image = draw(shot.image, markers: markers, region: region ?? shot.origin)
        try writePNG(image, to: request.outputPath)
        return ScreenshotResult(
            outputPath: request.outputPath,
            width: image.width,
            height: image.height,
            captureBackend: shot.backend,
            overlay: markers,
            overlayTruncated: false
        )
    }

    private static func captureScreenCaptureKit(_ request: ScreenshotRequest) async throws -> Shot {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else {
            throw MacUIError.backend("ScreenCaptureKit found no display")
        }
        let scale = OverlayGeometry.scale(
            imagePixels: Double(display.width),
            regionPoints: Double(display.frame.width)
        )
        if let title = request.window {
            guard let window = content.windows.first(where: { ($0.title ?? "").localizedCaseInsensitiveContains(title) }) else {
                throw MacUIError.backend("no window titled \(title)")
            }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let config = SCStreamConfiguration()
            let pointWidth = max(window.frame.width, 1)
            let pointHeight = max(window.frame.height, 1)
            config.width = max(Int(pointWidth * scale), 1)
            config.height = max(Int(pointHeight * scale), 1)
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let topLeft = OverlayGeometry.axTopLeft(
                cgFrame: ElementFrame(
                    x: window.frame.origin.x,
                    y: window.frame.origin.y,
                    width: window.frame.width,
                    height: window.frame.height
                ),
                primaryHeight: display.frame.height
            )
            return Shot(
                image: image,
                origin: ElementFrame(x: topLeft.x, y: topLeft.y, width: window.frame.width, height: window.frame.height),
                backend: "ScreenCaptureKit"
            )
        }
        let filter: SCContentFilter
        if let appName = request.app {
            let wanted = appName.lowercased()
            let windows = content.windows.filter { window in
                let owner = window.owningApplication
                return owner?.applicationName.lowercased() == wanted
                    || owner?.bundleIdentifier.lowercased() == wanted
            }
            filter = SCContentFilter(display: display, including: windows)
        } else {
            filter = SCContentFilter(display: display, excludingWindows: [])
        }
        let config = SCStreamConfiguration()
        config.width = display.width
        config.height = display.height
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let topLeft = OverlayGeometry.axTopLeft(
            cgFrame: ElementFrame(
                x: display.frame.origin.x,
                y: display.frame.origin.y,
                width: display.frame.width,
                height: display.frame.height
            ),
            primaryHeight: display.frame.height
        )
        return Shot(
            image: image,
            origin: ElementFrame(x: topLeft.x, y: topLeft.y, width: display.frame.width, height: display.frame.height),
            backend: "ScreenCaptureKit"
        )
    }

    /// Deprecated window-list capture, used only when ScreenCaptureKit fails.
    private static func legacyCapture(_ request: ScreenshotRequest) -> Shot? {
        let windowInfo = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        if let title = request.window {
            guard let info = windowInfo?.first(where: {
                (($0[kCGWindowName as String] as? String) ?? "").localizedCaseInsensitiveContains(title)
            }), let number = info[kCGWindowNumber as String] as? NSNumber else {
                return nil
            }
            let windowID = CGWindowID(number.uint32Value)
            guard let image = deprecatedWindowImage(windowID: windowID) else { return nil }
            return Shot(image: image, origin: .zero, backend: "CGWindowListCreateImage")
        }
        guard let image = deprecatedScreenImage() else { return nil }
        return Shot(image: image, origin: .zero, backend: "CGWindowListCreateImage")
    }

    @available(macOS, deprecated: 14)
    private static func deprecatedWindowImage(windowID: CGWindowID) -> CGImage? {
        CGWindowListCreateImage(.null, .optionIncludingWindow, windowID, [.boundsIgnoreFraming, .bestResolution])
    }

    @available(macOS, deprecated: 14)
    private static func deprecatedScreenImage() -> CGImage? {
        CGWindowListCreateImage(.null, .optionOnScreenOnly, kCGNullWindowID, [.bestResolution])
    }

    private static func draw(_ image: CGImage, markers: [OverlayMarker], region: ElementFrame) -> CGImage {
        guard !markers.isEmpty else { return image }
        let width = image.width
        let height = image.height
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let scale = OverlayGeometry.scale(
            imagePixels: Double(width),
            regionPoints: region.width > 0 ? region.width : Double(width)
        )
        context.setStrokeColor(CGColor(red: 0.95, green: 0.55, blue: 0.1, alpha: 1))
        context.setLineWidth(2)
        for marker in markers {
            let topLeft = OverlayGeometry.imageRect(
                axFrame: marker.frame,
                regionOriginX: region.x,
                regionOriginY: region.y,
                scale: scale
            )
            let rect = OverlayGeometry.contextRect(topLeftRect: topLeft, imageHeight: Double(height))
            let cgRect = CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
            context.stroke(cgRect)
            if let text = CFAttributedStringCreate(nil, "\(marker.number)" as CFString, nil) {
                let line = CTLineCreateWithAttributedString(text)
                context.textPosition = CGPoint(x: cgRect.minX + 3, y: cgRect.minY + 3)
                CTLineDraw(line, context)
            }
        }
        return context.makeImage() ?? image
    }

    private static func writePNG(_ image: CGImage, to path: String) throws {
        let url = URL(fileURLWithPath: path)
        let parent = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parent.path) {
            throw MacUIError.backend("directory does not exist: \(parent.path)")
        }
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw MacUIError.backend("could not create a PNG at \(path)")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw MacUIError.backend("could not write \(path)")
        }
    }
}
#endif
