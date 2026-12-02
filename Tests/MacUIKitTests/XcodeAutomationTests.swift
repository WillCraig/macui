import XCTest
@testable import MacUIKit

final class XcodeAutomationTests: XCTestCase {
    func testQueryResolutionPrefersOneMatchAndFallsBack() {
        let radio = tree(RawElement(role: "AXApplication", children: [
            RawElement(role: "AXWindow", title: "Xcode", children: [
                RawElement(role: "AXRadioButton", help: "Show the Report navigator"),
            ]),
        ]))
        guard case .one(let hit) = XcodeQuery.resolve(in: radio, queries: XcodeSurface.reportNavigatorQueries) else {
            return XCTFail("radio button was not resolved")
        }
        XCTAssertEqual(hit.role, "AXRadioButton")

        let ambiguous = tree(RawElement(role: "AXApplication", children: [
            RawElement(role: "AXWindow", title: "Xcode", children: [
                RawElement(role: "AXButton", title: "Report Navigator"),
                RawElement(role: "AXButton", title: "Report Navigator"),
            ]),
        ]))
        guard case .ambiguous = XcodeQuery.resolve(in: ambiguous, queries: XcodeSurface.reportNavigatorQueries) else {
            return XCTFail("duplicate titles should be ambiguous")
        }

        let identified = tree(RawElement(role: "AXApplication", children: [
            RawElement(role: "AXWindow", title: "Xcode", children: [
                RawElement(role: "AXButton", title: "Report Navigator", identifier: "reportNavigatorButton"),
                RawElement(role: "AXButton", title: "Report Navigator"),
            ]),
        ]))
        guard case .one(let specific) = XcodeQuery.resolve(in: identified, queries: XcodeSurface.reportNavigatorQueries) else {
            return XCTFail("identifier should win")
        }
        XCTAssertEqual(specific.identifier, "reportNavigatorButton")

        let runs = tree(RawElement(role: "AXApplication", children: [
            RawElement(role: "AXButton", title: "Run testFoo"),
            RawElement(role: "AXButton", title: "Run testFoo"),
        ]))
        guard case .ambiguous = XcodeQuery.runButton(in: runs, testName: "testFoo") else {
            return XCTFail("duplicate run buttons should be ambiguous")
        }
        guard case .one = XcodeQuery.runButton(in: radio, testName: "testMissing") else {
            XCTAssertEqual(XcodeQuery.runButton(in: radio, testName: "testMissing"), .missing)
            return
        }
        XCTFail("missing run button resolved")
    }

    func testResultReaderClassifiesNavigatorRows() {
        XCTAssertEqual(XcodeResultReader.classify("Build Succeeded"), "passed")
        XCTAssertEqual(XcodeResultReader.classify("Test Failed"), "failed")
        XCTAssertEqual(XcodeResultReader.classify("error: cannot find symbol"), "failed")
        XCTAssertEqual(XcodeResultReader.classify("warning: unused variable"), "warning")
        XCTAssertEqual(try XcodeTestName.lastComponent("MyAppTests/MyClass/testFoo()"), "testFoo")
        XCTAssertThrowsError(try XcodeTestName.lastComponent("///"))
        XCTAssertEqual(XcodeSurface.bundleIdentifier, SafetyGuard.xcodeBundles[0])
        XCTAssertTrue(SafetyGuard.isExactXcodeBundle("COM.APPLE.DT.XCODE"))
        XCTAssertFalse(SafetyGuard.isExactXcodeBundle("com.apple.dt.Xcode.helper"))
        XCTAssertFalse(SafetyGuard.isExactXcodeBundle(nil))

        let root = tree(TestFixtures.xcodeRoot(
            reportBuild: "Build Succeeded",
            reportTest: "Test Failed",
            includeMCPSheet: false,
            mcpText: ""
        ))
        let build = XcodeResultReader.read(
            root: root,
            listIdentifier: XcodeSurface.reportListIdentifier,
            navigator: "report",
            containing: "build"
        )
        XCTAssertEqual(build.failureCount, 0)
        XCTAssertEqual(build.items.map(\.title), ["Build"])
        let tests = XcodeResultReader.read(
            root: root,
            listIdentifier: XcodeSurface.reportListIdentifier,
            navigator: "report",
            containing: "test"
        )
        XCTAssertEqual(tests.failureCount, 1)
        XCTAssertEqual(XcodeResultReader.exitCode(for: tests, requireRows: true), 4)
        let missing = XcodeResultReader.read(root: root, listIdentifier: "nope", navigator: "report")
        XCTAssertEqual(XcodeResultReader.exitCode(for: missing, requireRows: true), 1)
        XCTAssertEqual(XcodeResultReader.exitCode(for: missing, requireRows: false), 0)
        let issues = XcodeResultReader.read(
            root: root,
            listIdentifier: XcodeSurface.issueListIdentifier,
            navigator: "issue"
        )
        XCTAssertEqual(issues.failureCount, 1)
        XCTAssertEqual(issues.warningCount, 1)
        let devices = XcodeResultReader.simulatorNames(
            in: flatten(root).first { $0.identifier == "destinationPopUp" }!
        )
        XCTAssertEqual(devices, ["iPhone 16 Simulator", "iPad Air Simulator"])
    }

    func testCommandParserRejectsBypassesAndIncompleteInvocations() throws {
        let build = try XcodeCommand.parse(
            positionals: ["build"],
            flags: ["scheme": "App", "destination": "iPhone 16"]
        )
        XCTAssertEqual(build, .build(scheme: "App", destination: "iPhone 16"))
        let test = try XcodeCommand.parse(
            positionals: ["test"],
            flags: ["only-testing": "MyAppTests/MyClass/testFoo", "until-failure": "3"]
        )
        XCTAssertEqual(
            test,
            .test(scheme: nil, destination: nil, onlyTesting: "MyAppTests/MyClass/testFoo", untilFailure: 3)
        )
        XCTAssertThrowsError(try XcodeCommand.parse(positionals: ["test"], flags: ["until-failure": "2"]))
        XCTAssertThrowsError(try XcodeCommand.parse(positionals: ["test"], flags: ["until-failure": "0"]))
        XCTAssertThrowsError(try XcodeCommand.parse(positionals: ["confirm", "allow"], flags: [:]))
        XCTAssertThrowsError(try XcodeCommand.parse(positionals: ["settings"], flags: [:]))
        XCTAssertThrowsError(try XcodeCommand.parse(positionals: ["product", "deploy"], flags: [:]))
        XCTAssertThrowsError(try XcodeCommand.parse(positionals: ["scheme"], flags: ["select": "A>B"]))
        XCTAssertThrowsError(try XcodeCommand.parse(positionals: ["build"], flags: ["force": "1"]))
        XCTAssertEqual(try XcodeSurface.productTitle("clean"), "Clean Build Folder")
    }

    func testDecisionFileIsOffByDefaultAndRejectsOtherBundles() async throws {
        let store = try tempStore()
        XCTAssertFalse(store.isOptedIn())
        XCTAssertNil(store.load())
        let output = CaptureOutput()
        let status = await MacUICLI.run(
            ["macui", "config", "allow-xcode-mcp-approval", "status"],
            output: output,
            decisions: store
        )
        XCTAssertEqual(status, 0)
        XCTAssertTrue(output.stdoutText().contains("\"enabled\":false"))
        XCTAssertTrue(output.stdoutText().contains("com.apple.dt.Xcode"))
        XCTAssertFalse(output.stdoutText().contains("\"enabled\":true"))

        let wrong = CaptureOutput()
        let rejected = await MacUICLI.run(
            ["macui", "config", "allow-xcode-mcp-approval", "enable", "--bundle", "com.apple.Notes"],
            output: wrong,
            decisions: store
        )
        XCTAssertEqual(rejected, 1)
        XCTAssertTrue(wrong.stdoutText().contains("\"blocked\":false"))
        XCTAssertFalse(store.isOptedIn())

        let enabled = CaptureOutput()
        let code = await MacUICLI.run(
            ["macui", "config", "allow-xcode-mcp-approval", "--bundle", "COM.APPLE.DT.XCODE", "--caller", "agent-loop"],
            output: enabled,
            decisions: store
        )
        XCTAssertEqual(code, 0, enabled.stdoutText())
        XCTAssertTrue(store.isOptedIn())
        let decision = try XCTUnwrap(store.load())
        XCTAssertEqual(decision.bundleIdentifier, "com.apple.dt.Xcode")
        XCTAssertEqual(decision.caller, "agent-loop")
        XCTAssertEqual(decision.kind, XcodeMCPApprovalStore.kind)
        XCTAssertTrue(decision.enabled)
        XCTAssertTrue(decision.note.contains("com.apple.dt.Xcode"))
        XCTAssertFalse(decision.note.contains("override flag"))

        let tampered = XcodeMCPApprovalDecision(
            kind: XcodeMCPApprovalStore.kind,
            enabled: true,
            bundleIdentifier: "com.apple.Notes",
            updatedAt: "2026-12-02T00:00:00Z",
            caller: "tamper",
            note: decision.note
        )
        let encoder = JSONEncoder()
        try encoder.encode(tampered).write(to: store.decisionURL)
        XCTAssertFalse(store.isOptedIn())
        let statusAfterTamper = CaptureOutput()
        let tamperedStatus = await MacUICLI.run(
            ["macui", "config", "allow-xcode-mcp-approval", "status"],
            output: statusAfterTamper,
            decisions: store
        )
        XCTAssertEqual(tamperedStatus, 0)
        XCTAssertTrue(statusAfterTamper.stdoutText().contains("\"enabled\":false"))
        XCTAssertTrue(statusAfterTamper.stdoutText().contains("com.apple.Notes"))

        try Data("{}".utf8).write(to: store.decisionURL)
        XCTAssertFalse(store.isOptedIn())

        _ = try store.enable(bundle: "com.apple.dt.Xcode", caller: "will")
        XCTAssertTrue(store.isOptedIn())
        let disabled = CaptureOutput()
        let disabledCode = await MacUICLI.run(
            ["macui", "config", "allow-xcode-mcp-approval", "disable", "--caller", "will"],
            output: disabled,
            decisions: store
        )
        XCTAssertEqual(disabledCode, 0)
        XCTAssertFalse(store.isOptedIn())
        XCTAssertEqual(store.load()?.enabled, false)
        XCTAssertEqual(store.load()?.caller, "will")
    }

    func testOptInIsNotAmbientAndOnlyTheXcodeAllowPressIsLogged() async throws {
        let store = try tempStore()
        _ = try store.enable(bundle: "com.apple.dt.Xcode", caller: "stored")
        let fixture = TestFixtures.xcodeFixture(
            includeMCPSheet: true,
            mcpText: "Allow the agent to use the MCP server? \(TestFixtures.sentinel)"
        )
        let (blockedDriver, blockedBackend) = TestFixtures.xcodeDriver(fixture)
        let blockedOutput = CaptureOutput()
        let blocked = await MacUICLI.run(
            ["macui", "press", "--app", "com.apple.dt.Xcode", "identifier=mcpAllow"],
            driver: blockedDriver,
            output: blockedOutput,
            decisions: store
        )
        XCTAssertEqual(blocked, 3)
        XCTAssertTrue(blockedOutput.stdoutText().contains("\"blocked\":true"))
        XCTAssertTrue(blockedOutput.stdoutText().contains("approvalDialog"))
        XCTAssertFalse(blockedOutput.stdoutText().contains(TestFixtures.sentinel))
        let blockedEvents = await blockedBackend.recordedEvents()
        XCTAssertTrue(blockedEvents.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.auditLogURL.path))

        let backend = MockAXBackend(fixtures: [fixture])
        let allowedOutput = CaptureOutput()
        let allowed = await MacUICLI.run(
            ["macui", "press", "--caller", "agent-loop", "--app", "com.apple.dt.Xcode", "identifier=mcpAllow"],
            output: allowedOutput,
            decisions: store,
            makeDriver: { session in
                UIDriver(backend: backend, session: session)
            }
        )
        XCTAssertEqual(allowed, 0, allowedOutput.stdoutText())
        let records = try XcodeMCPApprovalAudit.records(at: store.auditLogURL.path)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].caller, "agent-loop")
        XCTAssertEqual(records[0].bundleIdentifier, "com.apple.dt.Xcode")
        XCTAssertTrue(records[0].dialogText.contains(TestFixtures.sentinel))
        XCTAssertEqual(records[0].action, "press")

        let demoBackend = MockAXBackend(fixtures: [TestFixtures.demoFixture()])
        let demo = UIDriver(
            backend: demoBackend,
            session: SafetySession(
                xcodeMCPApprovalEnabled: true,
                caller: "agent-loop",
                auditLogPath: store.auditLogURL.path
            )
        )
        let demoOutput = CaptureOutput()
        let demoCode = await MacUICLI.run(
            ["macui", "press", "--app", "MacUIDemo", "identifier=allowButton"],
            driver: demo,
            output: demoOutput
        )
        XCTAssertEqual(demoCode, 3)
        XCTAssertEqual(try XcodeMCPApprovalAudit.records(at: store.auditLogURL.path).count, 1)
        let demoEvents = await demoBackend.recordedEvents()
        XCTAssertTrue(demoEvents.isEmpty)
    }

    func testXcodeCommandsDriveTheMockTree() async throws {
        let (driver, backend) = TestFixtures.xcodeDriver(TestFixtures.xcodeFixture())
        let tree = try await driver.tree(app: XcodeSurface.bundleIdentifier, depth: 8)
        func path(identifier: String) -> String {
            flatten(tree).first { $0.identifier == identifier }!.path
        }
        let buildOutput = CaptureOutput()
        let build = await MacUICLI.run(
            ["macui", "xcode", "build", "--scheme", "App", "--destination", "iPhone 16 Simulator"],
            driver: driver,
            output: buildOutput
        )
        XCTAssertEqual(build, 0, buildOutput.stdoutText())
        let buildResult = try decode(buildOutput.stdoutText())
        XCTAssertEqual(buildResult.exitCode, 0)
        XCTAssertEqual(buildResult.command, "build")
        XCTAssertFalse(buildResult.blocked)
        var events = await backend.recordedEvents()
        XCTAssertEqual(events, [
            .press(path(identifier: "schemePopUp")),
            .menu(["Product", "Scheme", "App"]),
            .press(path(identifier: "destinationPopUp")),
            .menu(["Product", "Destination", "iPhone 16 Simulator"]),
            .menu(["Product", "Build"]),
            .press(path(identifier: "reportNavigatorButton")),
        ])

        let failedDriver = TestFixtures.xcodeDriver(
            TestFixtures.xcodeFixture(reportBuild: "Build Failed")
        ).0
        let failedOutput = CaptureOutput()
        let failed = await MacUICLI.run(["macui", "xcode", "build"], driver: failedDriver, output: failedOutput)
        XCTAssertEqual(failed, 4)
        XCTAssertTrue(failedOutput.stdoutText().contains("\"exitCode\":4"))
        XCTAssertTrue(failedOutput.stdoutText().contains("\"blocked\":false"))

        let testOutput = CaptureOutput()
        let tested = await MacUICLI.run(
            ["macui", "xcode", "test", "--only-testing", "MyAppTests/MyClass/testFoo", "--until-failure", "5"],
            driver: TestFixtures.xcodeDriver(
                TestFixtures.xcodeFixture(runResults: ["Passed", "Passed", "Failed"])
            ).0,
            output: testOutput
        )
        XCTAssertEqual(tested, 4, testOutput.stdoutText())
        let testResult = try decode(testOutput.stdoutText())
        XCTAssertEqual(testResult.attempts, 3)
        XCTAssertEqual(testResult.results?.failureCount, 1)

        let greenOutput = CaptureOutput()
        let green = await MacUICLI.run(
            ["macui", "xcode", "test", "--only-testing", "testFoo", "--until-failure", "2"],
            driver: TestFixtures.xcodeDriver(TestFixtures.xcodeFixture()).0,
            output: greenOutput
        )
        XCTAssertEqual(green, 0, greenOutput.stdoutText())
        XCTAssertEqual(try decode(greenOutput.stdoutText()).attempts, 2)

        let issueOutput = CaptureOutput()
        let issues = await MacUICLI.run(
            ["macui", "xcode", "results", "--navigator", "issue"],
            driver: driver,
            output: issueOutput
        )
        XCTAssertEqual(issues, 4)
        let issueResult = try decode(issueOutput.stdoutText())
        XCTAssertEqual(issueResult.results?.failureCount, 1)
        XCTAssertEqual(issueResult.results?.warningCount, 1)

        let simulatorOutput = CaptureOutput()
        let listed = await MacUICLI.run(["macui", "--pretty", "xcode", "simulator"], driver: driver, output: simulatorOutput)
        XCTAssertEqual(listed, 0, simulatorOutput.stdoutText())
        XCTAssertTrue(simulatorOutput.stdoutText().contains("iPhone 16 Simulator"))
        XCTAssertTrue(simulatorOutput.stdoutText().contains("exit: 0"))
        let beforeSelect = await backend.recordedEvents()
        let selectedOutput = CaptureOutput()
        let selected = await MacUICLI.run(
            ["macui", "xcode", "simulator", "--select", "iphone 16 simulator"],
            driver: driver,
            output: selectedOutput
        )
        XCTAssertEqual(selected, 0, selectedOutput.stdoutText())
        events = await backend.recordedEvents()
        XCTAssertEqual(Array(events.dropFirst(beforeSelect.count)), [
            .press(path(identifier: "destinationPopUp")),
            .menu(["Product", "Destination", "iPhone 16 Simulator"]),
        ])
        let macOutput = CaptureOutput()
        let mac = await MacUICLI.run(
            ["macui", "xcode", "simulator", "--select", "My Mac"],
            driver: driver,
            output: macOutput
        )
        XCTAssertEqual(mac, 1)
        let afterMac = await backend.recordedEvents()
        XCTAssertEqual(afterMac.count, events.count)

        let signingOutput = CaptureOutput()
        let signing = await MacUICLI.run(
            ["macui", "xcode", "signing", "--team", "Widget Team"],
            driver: driver,
            output: signingOutput
        )
        XCTAssertEqual(signing, 0, signingOutput.stdoutText())
        XCTAssertTrue(signingOutput.stdoutText().contains("Widget Team"))

        let settingsOutput = CaptureOutput()
        let settings = await MacUICLI.run(
            ["macui", "xcode", "settings", "--tab", "Intelligence"],
            driver: driver,
            output: settingsOutput
        )
        XCTAssertEqual(settings, 0, settingsOutput.stdoutText())
        XCTAssertTrue(settingsOutput.stdoutText().contains("Intelligence"))
        events = await backend.recordedEvents()
        XCTAssertTrue(events.contains(.menu(["Xcode", "Settings…"])))

        let notarizeOutput = CaptureOutput()
        let notarize = await MacUICLI.run(["macui", "xcode", "organizer", "notarize"], driver: driver, output: notarizeOutput)
        XCTAssertEqual(notarize, 0, notarizeOutput.stdoutText())
        events = await backend.recordedEvents()
        XCTAssertEqual(Array(events.suffix(3)), [
            .menu(["Window", "Organizer"]),
            .press(path(identifier: "archivesTab")),
            .press(path(identifier: "notarizeButton")),
        ])

        let archiveOutput = CaptureOutput()
        let archive = await MacUICLI.run(["macui", "xcode", "organizer", "archive"], driver: driver, output: archiveOutput)
        XCTAssertEqual(archive, 0, archiveOutput.stdoutText())
        events = await backend.recordedEvents()
        XCTAssertTrue(events.contains(.menu(["Product", "Archive"])))

        let confirmOutput = CaptureOutput()
        let confirm = await MacUICLI.run(["macui", "xcode", "confirm", "replace"], driver: driver, output: confirmOutput)
        XCTAssertEqual(confirm, 0, confirmOutput.stdoutText())
        events = await backend.recordedEvents()
        XCTAssertEqual(events.last, .press(path(identifier: "replaceButton")))

        let cleanOutput = CaptureOutput()
        let clean = await MacUICLI.run(["macui", "xcode", "product", "clean"], driver: driver, output: cleanOutput)
        XCTAssertEqual(clean, 0, cleanOutput.stdoutText())
        events = await backend.recordedEvents()
        XCTAssertEqual(events.last, .menu(["Product", "Clean Build Folder"]))

        let stopOutput = CaptureOutput()
        let stop = await MacUICLI.run(["macui", "xcode", "stop"], driver: driver, output: stopOutput)
        XCTAssertEqual(stop, 0, stopOutput.stdoutText())
        events = await backend.recordedEvents()
        XCTAssertEqual(events.last, .menu(["Product", "Stop"]))
    }

    func testBuildDoesNotPressAllowAndCanContinueAfterTheLoggedPress() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("macui-loop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let audit = directory.appendingPathComponent("audit.log").path
        let fixture = TestFixtures.xcodeFixture(includeMCPSheet: true)
        let session = SafetySession(xcodeMCPApprovalEnabled: true, caller: "agent-loop", auditLogPath: audit)
        let (openDriver, openBackend) = TestFixtures.xcodeDriver(fixture, session: session)
        let openOutput = CaptureOutput()
        let open = await MacUICLI.run(["macui", "xcode", "build"], driver: openDriver, output: openOutput)
        XCTAssertEqual(open, 3, openOutput.stdoutText())
        XCTAssertTrue(openOutput.stdoutText().contains("\"blocked\":true"))
        let openEvents = await openBackend.recordedEvents()
        XCTAssertTrue(openEvents.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audit))

        let dont = CaptureOutput()
        let dontCode = await MacUICLI.run(
            ["macui", "press", "--app", "com.apple.dt.Xcode", "identifier=mcpDontAllow"],
            driver: openDriver,
            output: dont
        )
        XCTAssertEqual(dontCode, 3)
        let dontEvents = await openBackend.recordedEvents()
        XCTAssertTrue(dontEvents.isEmpty)

        let (driver, backend) = TestFixtures.xcodeDriver(fixture, session: session)
        let allowOutput = CaptureOutput()
        let allow = await MacUICLI.run(
            ["macui", "press", "--app", "com.apple.dt.Xcode", "identifier=mcpAllow"],
            driver: driver,
            output: allowOutput
        )
        XCTAssertEqual(allow, 0, allowOutput.stdoutText())
        let records = try XcodeMCPApprovalAudit.records(at: audit)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].caller, "agent-loop")
        XCTAssertTrue(records[0].dialogText.contains("MCP"))
        let buildOutput = CaptureOutput()
        let build = await MacUICLI.run(["macui", "xcode", "build"], driver: driver, output: buildOutput)
        XCTAssertEqual(build, 0, buildOutput.stdoutText())
        let events = await backend.recordedEvents()
        XCTAssertEqual(events.map { event in
            switch event {
            case .press: "press"
            case .menu(let items): items.joined(separator: ">")
            default: "other"
            }
        }, ["press", "Product>Build", "press"])
    }

    func testHelpAndForceStayClosed() async throws {
        let help = CaptureOutput()
        let helpCode = await MacUICLI.run(["macui", "help"], output: help)
        XCTAssertEqual(helpCode, 0)
        XCTAssertTrue(help.stdoutText().contains("There is no override flag."))
        XCTAssertTrue(help.stdoutText().contains("allow-xcode-mcp-approval"))
        XCTAssertTrue(help.stdoutText().contains("until-failure"))
        XCTAssertTrue(help.stdoutText().contains("exit 4"))

        let forced = CaptureOutput()
        let forcedCode = await MacUICLI.run(["macui", "xcode", "build", "--force"], output: forced)
        XCTAssertEqual(forcedCode, 1)
        XCTAssertTrue(forced.stdoutText().contains("\"blocked\":false"))

        let linux = CaptureOutput()
        let linuxCode = await MacUICLI.run(
            ["macui", "xcode", "stop"],
            output: linux,
            makeDriver: { _ in nil }
        )
        XCTAssertEqual(linuxCode, 2)
        XCTAssertTrue(linux.stdoutText().contains("\"exitCode\":2"))

        let rules = CaptureOutput()
        let rulesCode = await MacUICLI.run(["macui", "safety-rules"], output: rules)
        XCTAssertEqual(rulesCode, 0)
        XCTAssertTrue(rules.stdoutText().contains("\"overrideFlagExists\":false"))
        XCTAssertTrue(rules.stdoutText().contains("off by default"))
    }

    private func tree(_ raw: RawElement) -> ElementSnapshot {
        TreeBuilder.build(raw: raw, app: TestFixtures.xcodeApp(), maxDepth: 8)
    }

    private func flatten(_ node: ElementSnapshot) -> [ElementSnapshot] {
        [node] + node.children.flatMap(flatten)
    }

    private func decode(_ text: String) throws -> XcodeRunResult {
        try JSONDecoder().decode(XcodeRunResult.self, from: Data(text.utf8))
    }

    private func tempStore() throws -> XcodeMCPApprovalStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("macui-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return XcodeMCPApprovalStore(directory: directory)
    }

}
