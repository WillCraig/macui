import Foundation
@testable import MacUIKit

enum TestFixtures {
    static let sentinel = "SENTINEL-hunter2-secret"

    static func app(
        name: String,
        bundle: String? = nil,
        process: String? = nil,
        pid: Int32 = 10
    ) -> AppInfo {
        AppInfo(name: name, bundleIdentifier: bundle, pid: pid, processName: process ?? name)
    }

    static func context(
        action: MutatingAction = .press,
        app: String = "Notes",
        bundle: String? = "com.apple.Notes",
        process: String? = nil,
        role: String = "AXButton",
        title: String? = "Run",
        label: String? = nil,
        identifier: String? = nil,
        kind: ContainerKind = .window,
        text: String = "Untitled",
        otherDialogs: [String] = [],
        windowTitle: String? = "Untitled",
        otherWindows: [String] = [],
        secure: Bool = false
    ) -> SafetyContext {
        SafetyContext(
            action: action,
            appName: app,
            bundleIdentifier: bundle,
            processName: process ?? app,
            role: role,
            title: title,
            label: label,
            identifier: identifier,
            containerKind: kind,
            containerText: text,
            otherDialogTexts: otherDialogs,
            windowTitle: windowTitle,
            otherWindowTitles: otherWindows,
            targetIsSecureTextField: secure || role == SafetyGuard.secureTextFieldRole
        )
    }

    static func demoRoot(document: String = "Editor notes", includePrompt: Bool = true) -> RawElement {
        var children = [
            RawElement(role: "AXTextField", title: "Name", value: "", identifier: "nameField"),
            RawElement(role: "AXTextArea", value: document),
            RawElement(role: "AXButton", title: "Run", identifier: "runButton"),
            RawElement(role: "AXButton", title: "Clear", identifier: "clearButton"),
            RawElement(
                role: "AXSecureTextField",
                title: "Password",
                value: sentinel,
                identifier: "passwordField",
                secure: true
            ),
            RawElement(role: "AXStaticText", value: "Idle", identifier: "statusLabel"),
        ]
        if includePrompt {
            children.append(
                RawElement(role: "AXSheet", title: "Camera access", children: [
                    RawElement(
                        role: "AXStaticText",
                        value: "MacUI Demo would like to access the camera."
                    ),
                    RawElement(role: "AXButton", title: "Don't Allow"),
                    RawElement(role: "AXButton", title: "Allow", identifier: "allowButton"),
                ])
            )
        }
        return RawElement(role: "AXApplication", children: [
            RawElement(
                role: "AXWindow",
                subrole: "AXStandardWindow",
                title: "MacUI Demo",
                children: children
            ),
        ])
    }

    static func demoFixture(includePrompt: Bool = true) -> MockFixture {
        MockFixture(
            app: app(name: "MacUIDemo", bundle: nil, process: "MacUIDemo", pid: 42),
            root: demoRoot(includePrompt: includePrompt),
            effectsOnPress: [
                "runButton": MockPressEffect(targetIdentifier: "statusLabel", value: "Ready"),
            ]
        )
    }

    static func driver(_ fixture: MockFixture) -> (UIDriver, MockAXBackend) {
        let backend = MockAXBackend(fixtures: [fixture])
        return (UIDriver(backend: backend), backend)
    }

    static func packageRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
