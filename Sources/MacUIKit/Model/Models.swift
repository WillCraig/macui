import Foundation

public struct AppInfo: Codable, Equatable, Sendable {
    public var name: String
    public var bundleIdentifier: String?
    public var pid: Int32
    public var processName: String

    public init(name: String, bundleIdentifier: String?, pid: Int32, processName: String) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.pid = pid
        self.processName = processName
    }
}

public struct ElementFrame: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let zero = ElementFrame(x: 0, y: 0, width: 0, height: 0)

    public var isEmpty: Bool { width <= 0 || height <= 0 }
}

/// One accessibility node after paths and container facts have been assigned.
/// `value` is nil for secure fields once `SafetyGuard.redact` has run.
public struct ElementSnapshot: Codable, Equatable, Sendable {
    public var path: String
    public var role: String
    public var subrole: String?
    public var title: String?
    public var label: String?
    public var value: String?
    public var identifier: String?
    public var help: String?
    public var enabled: Bool
    public var focused: Bool
    public var frame: ElementFrame
    public var secure: Bool
    public var valueRedacted: Bool
    public var containerKind: ContainerKind
    public var containerText: String
    public var windowTitle: String?
    public var appName: String
    public var bundleIdentifier: String?
    public var processName: String
    public var truncated: Bool
    public var children: [ElementSnapshot]

    public init(
        path: String,
        role: String,
        subrole: String? = nil,
        title: String? = nil,
        label: String? = nil,
        value: String? = nil,
        identifier: String? = nil,
        help: String? = nil,
        enabled: Bool,
        focused: Bool,
        frame: ElementFrame,
        secure: Bool,
        valueRedacted: Bool,
        containerKind: ContainerKind,
        containerText: String,
        windowTitle: String?,
        appName: String,
        bundleIdentifier: String?,
        processName: String,
        truncated: Bool,
        children: [ElementSnapshot]
    ) {
        self.path = path
        self.role = role
        self.subrole = subrole
        self.title = title
        self.label = label
        self.value = value
        self.identifier = identifier
        self.help = help
        self.enabled = enabled
        self.focused = focused
        self.frame = frame
        self.secure = secure
        self.valueRedacted = valueRedacted
        self.containerKind = containerKind
        self.containerText = containerText
        self.windowTitle = windowTitle
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.processName = processName
        self.truncated = truncated
        self.children = children
    }

    public func safetyContext(action: MutatingAction) -> SafetyContext {
        SafetyContext(
            action: action,
            appName: appName,
            bundleIdentifier: bundleIdentifier,
            processName: processName,
            role: role,
            subrole: subrole,
            title: title,
            label: label,
            identifier: identifier,
            containerKind: containerKind,
            containerText: containerText,
            windowTitle: windowTitle,
            targetIsSecureTextField: secure || role == SafetyGuard.secureTextFieldRole
        )
    }
}

/// Backend input, before paths and safety redaction.
public struct RawElement: Codable, Equatable, Sendable {
    public var role: String
    public var subrole: String?
    public var title: String?
    public var label: String?
    public var value: String?
    public var identifier: String?
    public var help: String?
    public var enabled: Bool
    public var focused: Bool
    public var frame: ElementFrame
    public var secure: Bool
    public var childrenTruncated: Bool
    public var children: [RawElement]

    public init(
        role: String,
        subrole: String? = nil,
        title: String? = nil,
        label: String? = nil,
        value: String? = nil,
        identifier: String? = nil,
        help: String? = nil,
        enabled: Bool = true,
        focused: Bool = false,
        frame: ElementFrame = .zero,
        secure: Bool = false,
        childrenTruncated: Bool = false,
        children: [RawElement] = []
    ) {
        self.role = role
        self.subrole = subrole
        self.title = title
        self.label = label
        self.value = value
        self.identifier = identifier
        self.help = help
        self.enabled = enabled
        self.focused = focused
        self.frame = frame
        self.secure = secure
        self.childrenTruncated = childrenTruncated
        self.children = children
    }
}

public struct ScreenshotRequest: Codable, Equatable, Sendable {
    public var app: String?
    public var window: String?
    public var outputPath: String
    public var overlay: Bool

    public init(app: String?, window: String?, outputPath: String, overlay: Bool) {
        self.app = app
        self.window = window
        self.outputPath = outputPath
        self.overlay = overlay
    }
}

public struct OverlayMarker: Codable, Equatable, Sendable {
    public var number: Int
    public var path: String
    public var role: String
    public var title: String?
    public var frame: ElementFrame

    public init(number: Int, path: String, role: String, title: String?, frame: ElementFrame) {
        self.number = number
        self.path = path
        self.role = role
        self.title = title
        self.frame = frame
    }
}

public struct ScreenshotResult: Codable, Equatable, Sendable {
    public var outputPath: String
    public var width: Int
    public var height: Int
    public var captureBackend: String
    public var overlay: [OverlayMarker]
    public var overlayTruncated: Bool

    public init(
        outputPath: String,
        width: Int,
        height: Int,
        captureBackend: String,
        overlay: [OverlayMarker],
        overlayTruncated: Bool
    ) {
        self.outputPath = outputPath
        self.width = width
        self.height = height
        self.captureBackend = captureBackend
        self.overlay = overlay
        self.overlayTruncated = overlayTruncated
    }
}

public enum PermissionState: String, Codable, Equatable, Sendable {
    case granted
    case notGranted
    case unavailable
}

public struct PermissionReport: Codable, Equatable, Sendable {
    public var accessibility: PermissionState
    public var screenRecording: PermissionState
    public var instructions: String
    /// Always false. macui does not prompt and does not change TCC.
    public var promptsOrModifiesTCC: Bool
    public var probe: String

    public init(
        accessibility: PermissionState,
        screenRecording: PermissionState,
        instructions: String,
        promptsOrModifiesTCC: Bool,
        probe: String
    ) {
        self.accessibility = accessibility
        self.screenRecording = screenRecording
        self.instructions = instructions
        self.promptsOrModifiesTCC = promptsOrModifiesTCC
        self.probe = probe
    }
}

public enum MacUIError: Error, Equatable, CustomStringConvertible, Sendable {
    case appNotFound(String)
    case ambiguousApp(String, Int)
    case elementNotFound(String)
    case ambiguousMatch(count: Int, selector: String)
    case disabled(path: String)
    case timeout(selector: String, seconds: Double)
    case invalidQuery(String)
    case invalidPath(String)
    case invalidKey(String)
    case invalidMenu(String)
    case invalidScript(String)
    case requiresMacOS(String)
    case backend(String)
    case missingFlag(String)

    public var description: String {
        switch self {
        case .appNotFound(let query):
            "No running application matches \"\(query)\"."
        case .ambiguousApp(let query, let count):
            "\(count) applications match \"\(query)\". Pass a bundle id."
        case .elementNotFound(let selector):
            "No element matches \(selector)."
        case .ambiguousMatch(let count, let selector):
            "\(count) elements match \(selector). Refine the query. Nothing was pressed or changed."
        case .disabled(let path):
            "Element \(path) is disabled. Nothing was pressed or changed."
        case .timeout(let selector, let seconds):
            "Timed out after \(seconds)s waiting for \(selector) to appear and be enabled."
        case .invalidQuery(let message):
            message
        case .invalidPath(let message):
            "Invalid element path: \(message)"
        case .invalidKey(let message):
            "Invalid key combo: \(message)"
        case .invalidMenu(let message):
            "Invalid menu path: \(message)"
        case .invalidScript(let message):
            "Invalid script: \(message)"
        case .requiresMacOS(let command):
            "\(command) requires macOS. This build can list safety rules and run the logic tests."
        case .backend(let message):
            message
        case .missingFlag(let message):
            message
        }
    }
}
