import XCTest
@testable import MacUIKit

final class SafetyGuardTests: XCTestCase {
    func testRuleTableMatchesEnumOrderAndContract() {
        let records = SafetyGuard.ruleRecords()
        XCTAssertEqual(records.map(\.name), SafetyRuleName.allCases.map(\.rawValue))
        let document = SafetyGuard.rulesDocument()
        XCTAssertEqual(document.rules, records)
        XCTAssertEqual(document.contract.exitCode, 3)
        XCTAssertFalse(document.contract.overrideFlagExists)
        XCTAssertFalse(document.contract.networkCalls)
        XCTAssertFalse(document.contract.randomBehavior)
        XCTAssertTrue(document.contract.firstMatchWins)
        XCTAssertTrue(document.contract.secureValuesRedacted)
        XCTAssertEqual(document.contract.mutatingActions, ["press", "set-value", "key", "focus", "menu"])
        let included = Set(SafetyGuard.rolesWhoseValueIsIncluded)
        XCTAssertFalse(included.contains("AXSecureTextField"))
        XCTAssertFalse(included.contains("AXTextField"))
        XCTAssertFalse(included.contains("AXTextArea"))
        let plain = SafetyGuard.rulesPlainText()
        for name in SafetyRuleName.allCases {
            XCTAssertTrue(plain.contains(name.rawValue), name.rawValue)
        }
        XCTAssertTrue(plain.contains("Does not block:"))
        XCTAssertTrue(plain.contains("SecurityAgent"))
        XCTAssertTrue(plain.contains("override flag: none"))
        XCTAssertTrue(plain.contains("off by default"))
        XCTAssertTrue(document.contract.xcodeMCPApprovalOptIn.contains("off by default"))
        XCTAssertFalse(document.contract.overrideFlagExists)
    }

    func testAllowDoesNotWriteOrThrow() {
        for action in MutatingAction.allCases {
            var called = false
            XCTAssertNoThrow(try SafetyGuard.enforce(TestFixtures.context(action: action), write: { _ in
                called = true
            }))
            XCTAssertFalse(called)
        }
    }

    func testSecureTextFieldBlocksEveryMutatingActionAndDescribesTheBlock() throws {
        let context = TestFixtures.context(
            action: .setValue,
            app: "MacUI Demo",
            bundle: "com.example.MacUIDemo",
            role: "AXSecureTextField",
            title: "Password",
            text: "Password\n\(TestFixtures.sentinel)",
            secure: true
        )
        var written = ""
        XCTAssertThrowsError(try SafetyGuard.enforce(context, write: { written = $0 })) { error in
            let blocked = error as? SafetyBlockedError
            XCTAssertEqual(blocked?.rule, .secureTextField)
            XCTAssertEqual(blocked?.message, written)
            XCTAssertEqual(SafetyBlockedError.exitCode, 3)
        }
        XCTAssertTrue(written.contains("blocked by safety rule secureTextField"))
        XCTAssertTrue(written.contains("action: set-value"))
        XCTAssertTrue(written.contains("app: MacUI Demo (com.example.MacUIDemo) process MacUI Demo"))
        XCTAssertTrue(written.contains("element: AXSecureTextField \"Password\""))
        XCTAssertTrue(written.contains("why: The target is a secure text field."))
        XCTAssertTrue(written.contains("exit: 3"))
        XCTAssertTrue(written.contains("A human must perform this interaction."))
        XCTAssertTrue(written.contains("There is no override flag."))
        XCTAssertFalse(written.contains(TestFixtures.sentinel))
        for action in MutatingAction.allCases {
            let decision = SafetyGuard.evaluate(TestFixtures.context(action: action, role: "AXSecureTextField", secure: true))
            guard case .block(let rule, _) = decision else {
                return XCTFail("\(action) was allowed")
            }
            XCTAssertEqual(rule, .secureTextField)
        }
    }

    func testSecureFieldInsideSecurityAgentReportsTheFieldRuleFirst() {
        let decision = SafetyGuard.evaluate(TestFixtures.context(
            app: "SecurityAgent",
            bundle: "com.apple.SecurityAgent",
            role: "AXSecureTextField",
            secure: true
        ))
        guard case .block(let rule, _) = decision else { return XCTFail("allowed") }
        XCTAssertEqual(rule, .secureTextField)
    }

    func testAuthProcessesAreExactAndBlockAnyControl() {
        let blocked = [
            ("SecurityAgent", "com.apple.SecurityAgent"),
            ("coreautha", "com.apple.coreautha"),
            ("CoreAuthUI", "com.apple.CoreAuthUI"),
            ("universalAccessAuthWarn", "com.apple.universalAccessAuthWarn"),
            ("tccd", "com.apple.tccd"),
            ("authorizationhost", "com.apple.authorizationhost"),
            ("LocalAuthenticationRemoteService", "com.apple.LocalAuthentication.UIAgent"),
            ("AuthenticationServicesAgent", "com.apple.AuthenticationServicesAgent"),
            ("loginwindow", "com.apple.loginwindow"),
        ]
        for (process, bundle) in blocked {
            let decision = SafetyGuard.evaluate(TestFixtures.context(app: process, bundle: bundle, process: process))
            guard case .block(let rule, let why) = decision else {
                return XCTFail("\(process) was allowed")
            }
            XCTAssertEqual(rule, .systemAuthProcess, process)
            XCTAssertTrue(why.contains(process), why)
            XCTAssertFalse(why.contains(TestFixtures.sentinel))
        }
        let allowed = SafetyGuard.evaluate(TestFixtures.context(app: "SecurityAgentHelper", bundle: "com.example.helper"))
        XCTAssertEqual(allowed, .allow)
        let prefix = SafetyGuard.evaluate(TestFixtures.context(app: "tccd-helper", process: "tccd-helper"))
        XCTAssertEqual(prefix, .allow)
    }

    func testUserNotificationCenterOnlyBlocksAuthUI() {
        let banner = SafetyGuard.evaluate(TestFixtures.context(
            app: "UserNotificationCenter",
            bundle: "com.apple.UserNotificationCenter",
            title: "Close",
            kind: .window,
            text: "Meeting in 5 minutes",
            windowTitle: "Notification"
        ))
        XCTAssertEqual(banner, .allow)
        let dialog = SafetyGuard.evaluate(TestFixtures.context(
            app: "UserNotificationCenter",
            bundle: "com.apple.UserNotificationCenter",
            title: "Close",
            kind: .systemDialog,
            text: "Hello",
            windowTitle: "Notification"
        ))
        guard case .block(let rule, _) = dialog else { return XCTFail("dialog allowed") }
        XCTAssertEqual(rule, .systemAuthProcess)
    }

    func testPrivacyPaneMatchesTitlesOnlyInsideSystemSettings() {
        let displays = SafetyGuard.evaluate(TestFixtures.context(
            app: "System Settings",
            bundle: "com.apple.systempreferences",
            windowTitle: "Displays"
        ))
        XCTAssertEqual(displays, .allow)
        let general = SafetyGuard.evaluate(TestFixtures.context(
            app: "System Settings",
            bundle: "com.apple.systempreferences",
            title: "About",
            windowTitle: "General"
        ))
        XCTAssertEqual(general, .allow)
        let privacy = SafetyGuard.evaluate(TestFixtures.context(
            app: "System Settings",
            bundle: "com.apple.systempreferences",
            windowTitle: "Privacy & Security"
        ))
        guard case .block(let privacyRule, _) = privacy else { return XCTFail("privacy allowed") }
        XCTAssertEqual(privacyRule, .privacySettingsPane)
        let cameraButton = SafetyGuard.evaluate(TestFixtures.context(
            app: "System Preferences",
            process: "System Preferences",
            title: "Camera",
            windowTitle: "General"
        ))
        guard case .block(let cameraRule, _) = cameraButton else { return XCTFail("camera row allowed") }
        XCTAssertEqual(cameraRule, .privacySettingsPane)
        let notes = SafetyGuard.evaluate(TestFixtures.context(
            app: "Notes",
            windowTitle: "Accessibility"
        ))
        XCTAssertEqual(notes, .allow)
    }

    func testKeychainPromptsAndOrdinaryKeychainWindow() {
        let prompt = SafetyGuard.evaluate(TestFixtures.context(
            kind: .sheet,
            text: "Notes wants to use your confidential information stored in \(TestFixtures.sentinel) in your keychain.",
            windowTitle: "Keychain"
        ))
        guard case .block(let rule, let why) = prompt else { return XCTFail("prompt allowed") }
        XCTAssertEqual(rule, .keychainPrompt)
        XCTAssertTrue(why.contains("wants to use your confidential information"))
        XCTAssertFalse(why.contains(TestFixtures.sentinel))
        let mainWindow = SafetyGuard.evaluate(TestFixtures.context(
            app: "Keychain Access",
            bundle: "com.apple.keychainaccess",
            title: "Create",
            kind: .window,
            text: "Keychain Access\nCreate",
            windowTitle: "Keychain Access"
        ))
        XCTAssertEqual(mainWindow, .allow)
        let dialog = SafetyGuard.evaluate(TestFixtures.context(
            app: "Keychain Access",
            bundle: "com.apple.keychainaccess",
            title: "OK",
            kind: .dialog,
            text: "Are you sure?",
            windowTitle: "Keychain Access"
        ))
        guard case .block(let dialogRule, _) = dialog else { return XCTFail("keychain dialog allowed") }
        XCTAssertEqual(dialogRule, .keychainPrompt)
    }

    func testApprovalWordingRequiresAPermissionContext() {
        let allowance = SafetyGuard.evaluate(TestFixtures.context(
            title: "Allowance",
            kind: .dialog,
            text: "Allowance\npermission to edit the layout"
        ))
        XCTAssertEqual(allowance, .allow)
        let allowOnly = SafetyGuard.evaluate(TestFixtures.context(
            title: "Allow",
            kind: .sheet,
            text: "Allow duplicates in this list?"
        ))
        XCTAssertEqual(allowOnly, .allow)
        let accessWithoutApproval = SafetyGuard.evaluate(TestFixtures.context(
            title: "OK",
            kind: .dialog,
            text: "Demo would like to access the camera.\nOK\nCancel"
        ))
        XCTAssertEqual(accessWithoutApproval, .allow)
        let normalAllow = SafetyGuard.evaluate(TestFixtures.context(
            title: "Allow",
            kind: .window,
            text: "Allow",
            windowTitle: "Editor"
        ))
        XCTAssertEqual(normalAllow, .allow)

        let camera = SafetyGuard.evaluate(TestFixtures.context(
            title: "Allow",
            kind: .sheet,
            text: "Don’t Allow\nDemo would like to access the camera. \(TestFixtures.sentinel)"
        ))
        guard case .block(let cameraRule, let cameraWhy) = camera else { return XCTFail("camera dialog allowed") }
        XCTAssertEqual(cameraRule, .approvalDialog)
        XCTAssertTrue(cameraWhy.contains("don't allow") || cameraWhy.contains("would like to access"))
        XCTAssertFalse(cameraWhy.contains(TestFixtures.sentinel))

        let password = SafetyGuard.evaluate(TestFixtures.context(
            title: "OK",
            kind: .dialog,
            text: "Enter your password to continue."
        ))
        guard case .block(let passwordRule, _) = password else { return XCTFail("password dialog allowed") }
        XCTAssertEqual(passwordRule, .approvalDialog)
        let touch = SafetyGuard.evaluate(TestFixtures.context(
            kind: .systemDialog,
            text: "Confirm with Touch ID"
        ))
        guard case .block(let touchRule, _) = touch else { return XCTFail("touch id allowed") }
        XCTAssertEqual(touchRule, .approvalDialog)
    }

    func testXcodeAgentPromptIsBlockedAndEditorTextIsNot() throws {
        let mcp = TestFixtures.context(
            app: "Xcode",
            bundle: "com.apple.dt.Xcode",
            title: "Allow",
            kind: .sheet,
            text: "Allow the agent to use the MCP server? \(TestFixtures.sentinel)",
            windowTitle: "Xcode"
        )
        let blocked = SafetyGuard.evaluate(mcp)
        guard case .block(let rule, let why) = blocked else { return XCTFail("mcp prompt allowed") }
        XCTAssertEqual(rule, .approvalDialog)
        XCTAssertTrue(why.contains("mcp") || why.contains("agent"))
        XCTAssertFalse(why.contains(TestFixtures.sentinel))

        var optedIn = mcp
        optedIn.xcodeMCPApprovalEnabled = true
        XCTAssertEqual(SafetyGuard.evaluate(optedIn), .allow)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("macui-audit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let audit = directory.appendingPathComponent("audit.log").path
        var audited = optedIn
        audited.caller = "agent-loop"
        audited.auditLogPath = audit
        XCTAssertNoThrow(try SafetyGuard.enforce(audited, write: { message in
            XCTFail("allowed press wrote a block message: \(message)")
        }))
        let records = try XcodeMCPApprovalAudit.records(at: audit)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].caller, "agent-loop")
        XCTAssertEqual(records[0].action, "press")
        XCTAssertEqual(records[0].title, "Allow")
        XCTAssertEqual(records[0].bundleIdentifier, "com.apple.dt.Xcode")
        XCTAssertEqual(records[0].decision, "allow-xcode-mcp-approval")
        XCTAssertTrue(records[0].dialogText.contains(TestFixtures.sentinel))
        XCTAssertTrue(records[0].timestamp.contains("T"))
        let formatter = ISO8601DateFormatter()
        XCTAssertNotNil(formatter.date(from: records[0].timestamp))

        var missingLog = optedIn
        missingLog.auditLogPath = nil
        XCTAssertThrowsError(try SafetyGuard.enforce(missingLog)) { error in
            XCTAssertTrue((error as? MacUIError)?.description.contains("audit log") ?? false)
        }
        XCTAssertEqual(try XcodeMCPApprovalAudit.records(at: audit).count, 1)

        let always = TestFixtures.context(
            app: "Xcode",
            bundle: "com.apple.dt.Xcode",
            title: "Always Allow",
            kind: .sheet,
            text: "Always Allow the model context protocol server?",
            xcodeMCPApprovalEnabled: true,
            auditLogPath: audit
        )
        XCTAssertEqual(SafetyGuard.evaluate(always), .allow)

        let editor = TestFixtures.context(
            app: "Xcode",
            bundle: "com.apple.dt.Xcode",
            title: "Run",
            kind: .window,
            text: "mcp.swift\nRun",
            windowTitle: "mcp.swift",
            xcodeMCPApprovalEnabled: true,
            auditLogPath: audit
        )
        XCTAssertEqual(SafetyGuard.evaluate(editor), .allow)
        XCTAssertNoThrow(try SafetyGuard.enforce(editor))
        XCTAssertEqual(try XcodeMCPApprovalAudit.records(at: audit).count, 1)

        let agentOnly = SafetyGuard.evaluate(TestFixtures.context(
            app: "Xcode",
            bundle: "com.apple.dt.Xcode",
            kind: .dialog,
            text: "The agent finished indexing.",
            xcodeMCPApprovalEnabled: true
        ))
        XCTAssertEqual(agentOnly, .allow)
    }

    func testXcodeMCPApprovalOptInNeverLeaks() {
        let allowedSheet = "Allow the agent to use the MCP server?"
        func mcp(
            action: MutatingAction = .press,
            app: String = "Xcode",
            bundle: String? = "com.apple.dt.Xcode",
            process: String? = nil,
            role: String = "AXButton",
            title: String? = "Allow",
            label: String? = nil,
            kind: ContainerKind = .sheet,
            text: String = allowedSheet,
            otherDialogs: [String] = [],
            secure: Bool = false
        ) -> SafetyContext {
            TestFixtures.context(
                action: action,
                app: app,
                bundle: bundle,
                process: process,
                role: role,
                title: title,
                label: label,
                kind: kind,
                text: text,
                otherDialogs: otherDialogs,
                xcodeMCPApprovalEnabled: true,
                caller: "agent-loop",
                auditLogPath: "/tmp/macui-should-not-write.log"
            )
        }
        func assertBlocked(_ context: SafetyContext, _ expected: SafetyRuleName, _ note: String) {
            let decision = SafetyGuard.evaluate(context)
            guard case .block(let rule, let why) = decision else {
                return XCTFail("\(note) was allowed")
            }
            XCTAssertEqual(rule, expected, note)
            XCTAssertFalse(why.contains(TestFixtures.sentinel), note)
        }

        assertBlocked(mcp(app: "Xcode", bundle: "com.example.FakeXcode"), .approvalDialog, "wrong bundle")
        assertBlocked(mcp(app: "Xcode", bundle: nil), .approvalDialog, "name only")
        assertBlocked(mcp(bundle: "com.apple.dt.Xcode.helper"), .approvalDialog, "bundle suffix")
        assertBlocked(
            mcp(app: "Notes", bundle: "com.apple.Notes"),
            .approvalDialog,
            "other bundle"
        )
        assertBlocked(mcp(action: .key, kind: .window, otherDialogs: [allowedSheet]), .approvalDialog, "key")
        assertBlocked(mcp(action: .menu, role: "AXMenuItem", kind: .menu, otherDialogs: [allowedSheet]), .approvalDialog, "menu")
        assertBlocked(mcp(action: .setValue), .approvalDialog, "set-value")
        assertBlocked(mcp(action: .focus), .approvalDialog, "focus")
        assertBlocked(mcp(title: "Don't Allow"), .approvalDialog, "don't allow")
        assertBlocked(mcp(title: "OK"), .approvalDialog, "ok button")
        assertBlocked(mcp(role: "AXStaticText", title: "Allow"), .approvalDialog, "static text")
        assertBlocked(mcp(title: "Allow", label: "Don't Allow"), .approvalDialog, "mixed label")
        assertBlocked(
            mcp(text: "Allow the agent to use the MCP server. Enter your password."),
            .approvalDialog,
            "password wording"
        )
        assertBlocked(
            mcp(text: "Allow the agent. Demo would like to access the camera."),
            .approvalDialog,
            "camera permission"
        )
        assertBlocked(
            mcp(text: "Allow the agent to update the keychain."),
            .approvalDialog,
            "keychain wording"
        )
        assertBlocked(
            mcp(text: "Allow the agent to change privacy settings for MCP."),
            .approvalDialog,
            "privacy wording"
        )
        assertBlocked(
            TestFixtures.context(
                app: "System Settings",
                bundle: "com.apple.systempreferences",
                title: "Allow",
                kind: .window,
                text: "Allow",
                windowTitle: "Privacy & Security",
                xcodeMCPApprovalEnabled: true
            ),
            .privacySettingsPane,
            "privacy pane"
        )
        assertBlocked(
            TestFixtures.context(
                app: "SecurityAgent",
                bundle: "com.apple.SecurityAgent",
                process: "SecurityAgent",
                title: "Allow",
                kind: .dialog,
                text: allowedSheet,
                xcodeMCPApprovalEnabled: true
            ),
            .systemAuthProcess,
            "auth process"
        )
        assertBlocked(
            TestFixtures.context(
                app: "Keychain Access",
                bundle: "com.apple.keychainaccess",
                title: "Allow",
                kind: .dialog,
                text: "Allow the agent to use your keychain.",
                xcodeMCPApprovalEnabled: true
            ),
            .keychainPrompt,
            "keychain dialog"
        )
        assertBlocked(
            TestFixtures.context(
                app: "Xcode",
                bundle: "com.apple.dt.Xcode",
                role: "AXSecureTextField",
                title: "Password",
                kind: .sheet,
                text: allowedSheet,
                secure: true,
                xcodeMCPApprovalEnabled: true
            ),
            .secureTextField,
            "secure field"
        )
        assertBlocked(
            TestFixtures.context(
                app: "MacUI Demo",
                bundle: "com.example.MacUIDemo",
                title: "Allow",
                kind: .sheet,
                text: "Don’t Allow\nMacUI Demo would like to access the camera.",
                xcodeMCPApprovalEnabled: true
            ),
            .approvalDialog,
            "camera sheet outside Xcode"
        )
        assertBlocked(
            mcp(title: "Trust", text: "Allow the agent to use the MCP server?\nTrust"),
            .approvalDialog,
            "trust inside an MCP sheet"
        )

        let editor = SafetyGuard.evaluate(mcp(title: "Run", kind: .window, text: "mcp.swift\nRun"))
        XCTAssertEqual(editor, .allow)
    }

    func testKeyAndMenuSeeOtherOpenDialogs() {
        let dialog = "MacUI Demo would like to access the camera.\nAllow\nDon't Allow"
        let key = SafetyGuard.evaluate(TestFixtures.context(
            action: .key,
            role: "AXTextField",
            title: "Name",
            kind: .window,
            text: "Name",
            otherDialogs: [dialog],
            windowTitle: "MacUI Demo"
        ))
        guard case .block(let keyRule, _) = key else { return XCTFail("key allowed") }
        XCTAssertEqual(keyRule, .approvalDialog)
        let press = SafetyGuard.evaluate(TestFixtures.context(
            action: .press,
            role: "AXTextField",
            title: "Name",
            kind: .window,
            text: "Name",
            windowTitle: "MacUI Demo"
        ))
        XCTAssertEqual(press, .allow)
    }

    func testEvaluateBodyHasNoExtraConditionals() throws {
        let source = try String(contentsOf: TestFixtures.packageRoot().appendingPathComponent("Sources/MacUIKit/Safety/SafetyGuard.swift"), encoding: .utf8)
        let evaluate = try slice(source, "EVALUATE BEGIN", "EVALUATE END")
        XCTAssertTrue(evaluate.contains("for rule in rules"))
        XCTAssertTrue(evaluate.contains("if let detail = rule.matches(context)"))
        XCTAssertEqual(evaluate.components(separatedBy: "if ").count - 1, 1)
        XCTAssertFalse(evaluate.contains("AXSecure"))
        XCTAssertFalse(evaluate.contains("password"))
        XCTAssertFalse(evaluate.contains("SecurityAgent"))
        let enforce = try slice(source, "ENFORCE BEGIN", "ENFORCE END")
        XCTAssertTrue(enforce.contains("write(message)"))
        XCTAssertTrue(enforce.contains("throw SafetyBlockedError"))
        XCTAssertFalse(enforce.contains("sleep"))
        XCTAssertFalse(enforce.contains("URL"))
        XCTAssertFalse(enforce.contains("exit("))
    }

    func testSourceHasNoHiddenBehavior() throws {
        let root = TestFixtures.packageRoot().appendingPathComponent("Sources")
        let files = try swiftFiles(root)
        let forbidden = [
            "URLSession", "URLRequest", "NWConnection", "CFSocket",
            "CGRequestScreenCaptureAccess", "AXIsProcessTrustedWithOptions",
            "kAXTrustedCheckOptionPrompt", "arc4random", "SystemRandomNumberGenerator",
            ".random(in:", "Int.random", "Bool.random", "shuffle(",
            "http://", "https://", "URL(string:", "Process()", "dlopen",
            "--no-safety", "--force", "--unsafe", "bypassSafety",
        ]
        var references: [String: Int] = [:]
        var sleepFiles: [String] = []
        var exitFiles: [String] = []
        var trustedFiles: [String] = []
        var preflightFiles: [String] = []
        for url in files {
            let source = try String(contentsOf: url, encoding: .utf8)
            let code = stripLineComments(source)
            for token in forbidden where source.contains(token) {
                XCTFail("\(url.lastPathComponent) contains \(token)")
            }
            let name = url.lastPathComponent
            if name != "SafetyGuard.swift" {
                let count = code.components(separatedBy: "SafetyGuard.").count - 1
                if count > 0 { references[name] = count }
            }
            if code.contains("Task.sleep") { sleepFiles.append(name) }
            if code.contains("exit(") { exitFiles.append(name) }
            if code.contains("AXIsProcessTrusted") { trustedFiles.append(name) }
            if code.contains("CGPreflightScreenCaptureAccess") { preflightFiles.append(name) }
        }
        XCTAssertEqual(references, [
            "MacUICLI.swift": 2,
            "Models.swift": 1,
            "TreeBuilder.swift": 8,
            "UIDriver.swift": 6,
            "XcodeMCPApprovalStore.swift": 4,
        ])
        let driver = try String(contentsOf: root.appendingPathComponent("MacUIKit/Driver/UIDriver.swift"), encoding: .utf8)
        XCTAssertEqual(stripLineComments(driver).components(separatedBy: "SafetyGuard.enforce").count - 1, 5)
        XCTAssertEqual(sleepFiles, ["UIDriver.swift"])
        XCTAssertEqual(exitFiles, ["main.swift"])
        XCTAssertEqual(trustedFiles, ["PermissionProbe.swift"])
        XCTAssertEqual(preflightFiles, ["PermissionProbe.swift"])
    }

    func testDriverPressesANormalButtonAndRefusesTheSecureFieldAndDialog() async throws {
        let (driver, backend) = TestFixtures.driver(TestFixtures.demoFixture())
        let matches = try await driver.find(app: "MacUIDemo", selector: .query(ElementQuery(contains: TestFixtures.sentinel)))
        XCTAssertTrue(matches.isEmpty)
        let tree = try await driver.tree(app: "MacUIDemo", depth: 8)
        let flat = flatten(tree)
        let secure = try XCTUnwrap(flat.first { $0.identifier == "passwordField" })
        XCTAssertTrue(secure.valueRedacted)
        XCTAssertNil(secure.value)
        XCTAssertFalse(secure.containerText.contains(TestFixtures.sentinel))
        let run = try XCTUnwrap(flat.first { $0.identifier == "runButton" })
        XCTAssertFalse(run.containerText.contains("would like to access"))
        XCTAssertFalse(run.containerText.contains(TestFixtures.sentinel))
        _ = try await driver.press(app: "MacUIDemo", selector: .query(ElementQuery(title: "Run")))
        do {
            _ = try await driver.setValue(
                app: "MacUIDemo",
                selector: .query(ElementQuery(identifier: "passwordField")),
                value: "hunter2-typed"
            )
            XCTFail("set-value on the password field returned")
        } catch let error as SafetyBlockedError {
            XCTAssertEqual(error.rule, .secureTextField)
            XCTAssertFalse(error.message.contains("hunter2-typed"))
            XCTAssertFalse(error.message.contains(TestFixtures.sentinel))
        }
        let allow = try XCTUnwrap(flat.first { $0.identifier == "allowButton" })
        XCTAssertEqual(allow.containerKind, .sheet)
        do {
            _ = try await driver.press(app: "MacUIDemo", selector: .query(ElementQuery(identifier: "allowButton")))
            XCTFail("Allow in the camera sheet returned")
        } catch let error as SafetyBlockedError {
            XCTAssertEqual(error.rule, .approvalDialog)
        }
        do {
            try await driver.key(app: "MacUIDemo", combo: KeyCombo(modifiers: [], key: .named(.return)))
            XCTFail("key while the sheet is open returned")
        } catch let error as SafetyBlockedError {
            XCTAssertEqual(error.rule, .approvalDialog)
        }
        _ = try await driver.setValue(
            app: "MacUIDemo",
            selector: .query(ElementQuery(identifier: "nameField")),
            value: "Ada"
        )
        let events = await backend.recordedEvents()
        XCTAssertEqual(events, [
            .press("AXApplication[0]/AXWindow[0]/AXButton[0]"),
            .setValue(path: "AXApplication[0]/AXWindow[0]/AXTextField[0]", value: "Ada"),
        ])
        let stored = await backend.value(identifier: "passwordField")
        XCTAssertEqual(stored, TestFixtures.sentinel)
    }

    private func slice(_ source: String, _ start: String, _ end: String) throws -> String {
        guard let startRange = source.range(of: start), let endRange = source.range(of: end) else {
            XCTFail("missing markers \(start) \(end)")
            return ""
        }
        return String(source[startRange.upperBound..<endRange.lowerBound])
    }

    private func stripLineComments(_ source: String) -> String {
        source.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            guard let range = line.range(of: "//") else { return String(line) }
            return String(line[..<range.lowerBound])
        }.joined(separator: "\n")
    }

    private func swiftFiles(_ root: URL) throws -> [URL] {
        let urls = try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted()
        return urls.filter { $0.hasSuffix(".swift") }.map { root.appendingPathComponent($0) }
    }

    private func flatten(_ node: ElementSnapshot) -> [ElementSnapshot] {
        [node] + node.children.flatMap(flatten)
    }
}
