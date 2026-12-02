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
        secure: Bool = false,
        xcodeMCPApprovalEnabled: Bool = false,
        caller: String = "macui",
        auditLogPath: String? = nil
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
            targetIsSecureTextField: secure || role == SafetyGuard.secureTextFieldRole,
            xcodeMCPApprovalEnabled: xcodeMCPApprovalEnabled,
            caller: caller,
            auditLogPath: auditLogPath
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

    static func xcodeApp() -> AppInfo {
        app(name: "Xcode", bundle: "com.apple.dt.Xcode", process: "Xcode", pid: 7)
    }

    static func xcodeFixture(
        reportBuild: String = "Build Succeeded",
        reportTest: String = "Test Succeeded",
        runResults: [String] = ["Passed"],
        includeMCPSheet: Bool = false,
        mcpText: String = "Allow the agent to use the MCP server?"
    ) -> MockFixture {
        let results = runResults.isEmpty ? ["Passed"] : runResults
        var effects: [String: MockPressEffect] = [
            "settingsAccountsTab": MockPressEffect(targetIdentifier: "settingsContent", value: "Accounts"),
            "settingsComponentsTab": MockPressEffect(targetIdentifier: "settingsContent", value: "Components"),
            "settingsIntelligenceTab": MockPressEffect(targetIdentifier: "settingsContent", value: "Intelligence"),
            "teamPersonal": MockPressEffect(targetIdentifier: "signingTeamValue", value: "Personal Team"),
            "teamWidget": MockPressEffect(targetIdentifier: "signingTeamValue", value: "Widget Team"),
            "runTestButton": MockPressEffect(
                targetIdentifier: "testFooStatus",
                value: results[0],
                laterValues: Array(results.dropFirst())
            ),
        ]
        if includeMCPSheet {
            effects["mcpAllow"] = MockPressEffect(
                targetIdentifier: "mcpAllow",
                value: "pressed",
                removeIdentifier: "mcpSheet"
            )
        }
        return MockFixture(
            app: xcodeApp(),
            root: xcodeRoot(
                reportBuild: reportBuild,
                reportTest: reportTest,
                includeMCPSheet: includeMCPSheet,
                mcpText: mcpText
            ),
            effectsOnPress: effects
        )
    }

    static func xcodeDriver(
        _ fixture: MockFixture,
        session: SafetySession = .standard
    ) -> (UIDriver, MockAXBackend) {
        let backend = MockAXBackend(fixtures: [fixture])
        return (UIDriver(backend: backend, session: session), backend)
    }

    static func xcodeRoot(
        reportBuild: String,
        reportTest: String,
        includeMCPSheet: Bool,
        mcpText: String
    ) -> RawElement {
        var children: [RawElement] = [
            RawElement(role: "AXPopUpButton", title: "Scheme", identifier: "schemePopUp"),
            RawElement(
                role: "AXPopUpButton",
                title: "Destination",
                identifier: "destinationPopUp",
                children: [
                    RawElement(role: "AXMenuItem", title: "iPhone 16 Simulator", identifier: "simulator-iphone16"),
                    RawElement(role: "AXMenuItem", title: "iPad Air Simulator", identifier: "simulator-ipad"),
                    RawElement(role: "AXMenuItem", title: "My Mac", identifier: "destination-mac"),
                ]
            ),
            RawElement(
                role: "AXButton",
                title: "Issue Navigator",
                identifier: "issueNavigatorButton",
                help: "Show the Issue navigator"
            ),
            RawElement(
                role: "AXButton",
                title: "Test Navigator",
                identifier: "testNavigatorButton",
                help: "Show the Test navigator"
            ),
            RawElement(
                role: "AXButton",
                title: "Report Navigator",
                identifier: "reportNavigatorButton",
                help: "Show the Report navigator"
            ),
            RawElement(role: "AXGroup", identifier: "reportNavigatorList", children: [
                RawElement(role: "AXStaticText", title: "Build", value: reportBuild),
                RawElement(role: "AXStaticText", title: "Test", value: reportTest),
            ]),
            RawElement(role: "AXGroup", identifier: "issueNavigatorList", children: [
                RawElement(role: "AXStaticText", title: "main.swift", value: "error: cannot find symbol"),
                RawElement(role: "AXStaticText", title: "view.swift", value: "warning: unused variable"),
            ]),
            RawElement(role: "AXGroup", identifier: "testNavigatorList", children: [
                RawElement(role: "AXStaticText", title: "testFoo", value: "Passed", identifier: "testFooStatus"),
                RawElement(role: "AXButton", title: "Run testFoo", identifier: "runTestButton"),
                RawElement(role: "AXStaticText", title: "testBar", value: "Passed", identifier: "testBarStatus"),
                RawElement(role: "AXButton", title: "Run testBar", identifier: "runTestButton"),
            ]),
            RawElement(role: "AXButton", title: "Signing & Capabilities", identifier: "signingCapabilitiesTab"),
            RawElement(role: "AXGroup", identifier: "signingSection", children: [
                RawElement(role: "AXStaticText", title: "Signing", value: "Automatically manage signing"),
                RawElement(
                    role: "AXPopUpButton",
                    title: "Team",
                    identifier: "signingTeamPopUp",
                    children: [
                        RawElement(role: "AXMenuItem", title: "Personal Team", identifier: "teamPersonal"),
                        RawElement(role: "AXMenuItem", title: "Widget Team", identifier: "teamWidget"),
                    ]
                ),
                RawElement(role: "AXStaticText", title: "Team", value: "Personal Team", identifier: "signingTeamValue"),
            ]),
            RawElement(role: "AXButton", title: "Accounts", identifier: "settingsAccountsTab"),
            RawElement(role: "AXButton", title: "Components", identifier: "settingsComponentsTab"),
            RawElement(role: "AXButton", title: "Intelligence", identifier: "settingsIntelligenceTab"),
            RawElement(role: "AXStaticText", title: "Settings", value: "No tab", identifier: "settingsContent"),
            RawElement(role: "AXButton", title: "Archives", identifier: "archivesTab"),
            RawElement(role: "AXButton", title: "Distribute App", identifier: "distributeAppButton"),
            RawElement(role: "AXButton", title: "Notarize", identifier: "notarizeButton"),
            RawElement(role: "AXSheet", title: "Trust", identifier: "trustSheet", children: [
                RawElement(role: "AXStaticText", value: "Trust and open this project?"),
                RawElement(role: "AXButton", title: "Trust", identifier: "trustButton"),
                RawElement(role: "AXButton", title: "Cancel", identifier: "trustCancel"),
            ]),
            RawElement(role: "AXSheet", title: "Replace", identifier: "replaceSheet", children: [
                RawElement(role: "AXStaticText", value: "Replace the existing file?"),
                RawElement(role: "AXButton", title: "Replace", identifier: "replaceButton"),
            ]),
            RawElement(role: "AXSheet", title: "Revert", identifier: "revertSheet", children: [
                RawElement(role: "AXStaticText", value: "Revert changes to this file?"),
                RawElement(role: "AXButton", title: "Revert", identifier: "revertButton"),
            ]),
        ]
        if includeMCPSheet {
            children.append(
                RawElement(role: "AXSheet", title: "MCP", identifier: "mcpSheet", children: [
                    RawElement(role: "AXStaticText", value: mcpText),
                    RawElement(role: "AXButton", title: "Don't Allow", identifier: "mcpDontAllow"),
                    RawElement(role: "AXButton", title: "Allow", identifier: "mcpAllow"),
                ])
            )
        }
        return RawElement(role: "AXApplication", children: [
            RawElement(role: "AXWindow", subrole: "AXStandardWindow", title: "Xcode", children: children),
        ])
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
