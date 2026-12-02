import XCTest
@testable import MacUIKit

final class LogicTests: XCTestCase {
    func testPathIgnoresTitlesAndMatchesSuffix() throws {
        let path = try ElementPath.parse("AXWindow[0 \"MacUI Demo\"]/AXButton[1 \"Run\"]")
        XCTAssertEqual(path.canonical, "AXWindow[0]/AXButton[1]")
        let full = try ElementPath.parse("AXApplication[0]/AXWindow[0]/AXButton[1]")
        XCTAssertTrue(full.hasSuffix(path))
        XCTAssertThrowsError(try ElementPath.parse("Button[0]"))
    }

    func testQueryParser() throws {
        let query = try ElementQuery.parse("role=AXButton title=\"Run tests\" identifier=run contains=Ready")
        XCTAssertEqual(query.role, "AXButton")
        XCTAssertEqual(query.title, "Run tests")
        XCTAssertEqual(query.identifier, "run")
        XCTAssertEqual(query.contains, "Ready")
        XCTAssertThrowsError(try ElementQuery.parse("title=\"unterminated"))
        XCTAssertThrowsError(try ElementQuery.parse("bogus=1"))
        let selector = try ElementSelector.parse("role=AXButton title=Run")
        guard case .query = selector else { return XCTFail("expected query") }
    }

    func testTreeIndexesRolesAndKeepsDialogTextLocal() {
        let snapshot = TreeBuilder.build(
            raw: TestFixtures.demoRoot(),
            app: TestFixtures.app(name: "MacUIDemo"),
            maxDepth: 8
        )
        let flat = flatten(snapshot)
        let buttons = flat.filter { $0.role == "AXButton" }
        XCTAssertEqual(buttons.map(\.path), [
            "AXApplication[0]/AXWindow[0]/AXButton[0]",
            "AXApplication[0]/AXWindow[0]/AXButton[1]",
            "AXApplication[0]/AXWindow[0]/AXSheet[0]/AXButton[0]",
            "AXApplication[0]/AXWindow[0]/AXSheet[0]/AXButton[1]",
        ])
        let shallow = TreeBuilder.build(raw: TestFixtures.demoRoot(), app: TestFixtures.app(name: "MacUIDemo"), maxDepth: 0)
        XCTAssertTrue(shallow.children.isEmpty)
        XCTAssertTrue(shallow.truncated)
        let run = flat.first { $0.identifier == "runButton" }
        XCTAssertFalse(run?.containerText.contains(TestFixtures.sentinel) ?? true)
        XCTAssertFalse(run?.containerText.contains("would like to access") ?? true)
        let allow = flat.first { $0.identifier == "allowButton" }
        XCTAssertTrue(allow?.containerText.contains("would like to access") ?? false)
        XCTAssertEqual(allow?.containerKind, .sheet)
    }

    func testKeyAndMenuParsing() throws {
        let combo = try KeyCombo.parse("cmd+shift+k")
        XCTAssertEqual(combo.canonical, "shift+command+k")
        XCTAssertEqual(try KeyCombo.parse("shift+cmd+k").canonical, combo.canonical)
        XCTAssertThrowsError(try KeyCombo.parse("cmd+"))
        XCTAssertThrowsError(try KeyCombo.parse("cmd+shift"))
        XCTAssertEqual(try MenuPath.parse("File > New"), ["File", "New"])
        XCTAssertEqual(try MenuPath.parse("File>New…"), ["File", "New…"])
        XCTAssertEqual(MenuPath.normalizeTitle("New…"), "new")
        XCTAssertThrowsError(try MenuPath.parse("File >"))
    }

    func testOverlayMath() {
        let rect = OverlayGeometry.imageRect(
            axFrame: ElementFrame(x: 100, y: 50, width: 10, height: 20),
            regionOriginX: 80,
            regionOriginY: 40,
            scale: 2
        )
        XCTAssertEqual(rect, ElementFrame(x: 40, y: 20, width: 20, height: 40))
        let flipped = OverlayGeometry.contextRect(topLeftRect: ElementFrame(x: 0, y: 0, width: 10, height: 10), imageHeight: 100)
        XCTAssertEqual(flipped.y, 90)
        let origin = OverlayGeometry.axTopLeft(
            cgFrame: ElementFrame(x: 0, y: 0, width: 100, height: 80),
            primaryHeight: 80
        )
        XCTAssertEqual(origin.x, 0)
        XCTAssertEqual(origin.y, 0)
        XCTAssertEqual(MacUIDefaults.waitPollNanoseconds, 200_000_000)
    }

    func testScriptStopsOnSafetyBlockAndOnAMissingElement() async throws {
        let (driver, backend) = TestFixtures.driver(TestFixtures.demoFixture())
        var script = try AutomationScript.load(
            from: Data(contentsOf: TestFixtures.packageRoot().appendingPathComponent("Demo/expect-blocked.json"))
        )
        let blocked = await ScriptRunner().run(script, driver: driver)
        XCTAssertFalse(blocked.ok)
        XCTAssertEqual(blocked.exitCode, 3)
        XCTAssertEqual(blocked.stoppedAt, 0)
        XCTAssertEqual(blocked.steps.count, 1)
        XCTAssertEqual(blocked.steps[0].rule, "secureTextField")
        XCTAssertFalse(blocked.error?.contains("hunter2-typed") ?? true)
        let blockedEvents = await backend.recordedEvents()
        XCTAssertTrue(blockedEvents.isEmpty)

        script = AutomationScript(name: "partial", steps: [
            AutomationStep(action: .press, app: "MacUIDemo", query: "identifier=clearButton"),
            AutomationStep(action: .press, app: "MacUIDemo", query: "identifier=missing"),
            AutomationStep(action: .press, app: "MacUIDemo", query: "identifier=runButton"),
        ])
        let failed = await ScriptRunner().run(script, driver: driver)
        XCTAssertEqual(failed.exitCode, 1)
        XCTAssertEqual(failed.stoppedAt, 1)
        XCTAssertEqual(failed.steps.count, 2)
        let events = await backend.recordedEvents()
        XCTAssertEqual(events.count, 1)
    }

    func testDemoScriptDrivesTheMock() async throws {
        let (driver, backend) = TestFixtures.driver(TestFixtures.demoFixture(includePrompt: false))
        var script = try AutomationScript.load(
            from: Data(contentsOf: TestFixtures.packageRoot().appendingPathComponent("Demo/demo-script.json"))
        )
        let directory = FileManager.default.temporaryDirectory
        let output = directory.appendingPathComponent("macui-demo-\(UUID().uuidString).png").path
        let index = try XCTUnwrap(script.steps.firstIndex { $0.action == .screenshot })
        script.steps[index].output = output
        let report = await ScriptRunner().run(script, driver: driver)
        XCTAssertEqual(report.exitCode, 0, report.error ?? "")
        XCTAssertEqual(report.steps.count, 6)
        XCTAssertTrue(FileManager.default.fileExists(atPath: output))
        let events = await backend.recordedEvents()
        XCTAssertEqual(events.map(\.self), [
            .setValue(path: "AXApplication[0]/AXWindow[0]/AXTextField[0]", value: "Ada"),
            .press("AXApplication[0]/AXWindow[0]/AXButton[0]"),
            .menu(["File", "New"]),
            .screenshot(output),
        ])
        try? FileManager.default.removeItem(atPath: output)
    }

    func testCommandLineSafetyRulesPermissionsAndRefusals() async throws {
        let capture = CaptureOutput()
        let help = await MacUICLI.run(["macui", "safety-rules"], output: capture)
        XCTAssertEqual(help, 0)
        let stdout = capture.stdoutText()
        XCTAssertTrue(stdout.contains("\"secureTextField\""))
        XCTAssertTrue(stdout.contains("\"overrideFlagExists\":false"))
        XCTAssertFalse(stdout.contains("\n "))
        let pretty = CaptureOutput()
        let prettyCode = await MacUICLI.run(["macui", "--pretty", "safety-rules"], output: pretty)
        XCTAssertEqual(prettyCode, 0)
        XCTAssertTrue(pretty.stdoutText().contains("Does not block:"))

        let linuxApps = CaptureOutput()
        let appsCode = await MacUICLI.run(["macui", "apps"], output: linuxApps)
        #if os(macOS)
        XCTAssertEqual(appsCode, 0)
        XCTAssertTrue(linuxApps.stdoutText().contains("\"ok\":true"))
        #else
        XCTAssertEqual(appsCode, 2)
        XCTAssertTrue(linuxApps.stdoutText().contains("\"exitCode\":2"))
        #endif

        let permissions = CaptureOutput()
        let permissionsCode = await MacUICLI.run(["macui", "permissions"], output: permissions)
        #if os(macOS)
        XCTAssertEqual(permissionsCode, 0)
        #else
        XCTAssertEqual(permissionsCode, 2)
        XCTAssertTrue(permissions.stdoutText().contains("\"unavailable\""))
        #endif
        XCTAssertTrue(permissions.stdoutText().contains("\"promptsOrModifiesTCC\":false"))
        XCTAssertTrue(permissions.stdoutText().contains("Accessibility"))
        XCTAssertFalse(permissions.stdoutText().contains("AXIsProcessTrustedWithOptions"))

        let forced = CaptureOutput()
        let forcedCode = await MacUICLI.run(["macui", "press", "--force"], output: forced)
        XCTAssertEqual(forcedCode, 1)
        XCTAssertTrue(forced.stdoutText().contains("\"blocked\":false"))

        let (driver, backend) = TestFixtures.driver(TestFixtures.demoFixture())
        let pressed = CaptureOutput()
        let code = await MacUICLI.run(
            ["macui", "press", "--app", "MacUIDemo", "identifier=runButton"],
            driver: driver,
            output: pressed
        )
        XCTAssertEqual(code, 0)
        XCTAssertTrue(pressed.stdoutText().contains("\"ok\":true"))
        let refused = CaptureOutput()
        let blocked = await MacUICLI.run(
            ["macui", "set-value", "--app", "MacUIDemo", "identifier=passwordField", "hunter2-typed"],
            driver: driver,
            output: refused
        )
        XCTAssertEqual(blocked, 3)
        XCTAssertTrue(refused.stdoutText().contains("\"blocked\":true"))
        XCTAssertTrue(refused.stdoutText().contains("\"rule\":\"secureTextField\""))
        XCTAssertFalse(refused.stdoutText().contains("hunter2-typed"))
        let events = await backend.recordedEvents()
        XCTAssertEqual(events.count, 1)
        if case .press = events[0] {} else { XCTFail("expected the Run press only") }
    }

    func testWaitTimeoutDoesNotSleepWhenTheDeadlineIsAlreadyDue() async {
        let (driver, _) = TestFixtures.driver(TestFixtures.demoFixture())
        do {
            _ = try await driver.wait(
                app: "MacUIDemo",
                selector: .query(ElementQuery(identifier: "missing")),
                timeout: 0
            )
            XCTFail("wait returned")
        } catch let error as MacUIError {
            XCTAssertTrue(error.description.contains("Timed out"))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    private func flatten(_ node: ElementSnapshot) -> [ElementSnapshot] {
        [node] + node.children.flatMap(flatten)
    }
}
