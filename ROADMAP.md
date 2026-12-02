# Roadmap

`macui` 0.1 is a library, a CLI, a mockable safety guard, and a small demo. The live Accessibility backend exists and has not been verified on a Mac from this environment. These are the next slices, in the order they unlock real use.

## Confirm the live backend on a Mac

Build `macui` and `MacUIDemo` on macOS 14+, grant Accessibility and Screen Recording by hand, and run the steps in the README. Fix whatever the accessibility tree, menu walk, or key posting actually does. Record which System Settings panes and SecurityAgent dialogs the current catalogs catch, and which wording they miss, by extending the lists in `SafetyGuard.swift` rather than adding a second check.

## Element-numbered screenshots for a vision model

`--overlay` already asks for numbered boxes. The coordinate conversion from an accessibility frame to the captured image is an unverified assumption (`OverlayGeometry.axTopLeft`). On a Mac, capture a known window, compare each box to the control it names, and correct the origin. Cap and truncation behavior should stay explicit in the JSON so a model can tell when a number was not drawn.

## MCP wrapper

Expose the existing commands as an MCP server that a desktop agent can call: the read commands, the five mutating commands, `screenshot` with overlay numbers, and `safety-rules`. The server should pass each mutating call through `UIDriver` unchanged. A block stays exit 3 with the same stderr text. The wrapper must not add a bypass, a retry, or a second classifier.

## Recording and replay

Record a session as the same JSON `macui run` already executes: app, query or path, and the action. Replay goes through `ScriptRunner`. Recording should store the safety decision that was made, not a way to skip it. Secure field values are not recorded.

## Xcode surface

`macui xcode` drives scheme and destination selection, Build/Run/Test/Stop, the Product menu, the report, issue, and test navigators, a single test with `--until-failure`, the Simulator names under the destination popup, Signing & Capabilities, Settings tabs, and Organizer archive, distribute, and notarize. The commands are in the README. They go through `ScriptRunner` and `UIDriver`. Build and test do not press Allow.

The queries live in `Sources/MacUIKit/Xcode/XcodeSurface.swift`. Unit tests resolve them against a mock accessibility tree. They have not been compared with a live Xcode. On a Mac, check:

- Product menu titles, including Clean Build Folder, and Product > Scheme / Product > Destination.
- Toolbar scheme and destination popups against `schemePopupQueries` and `destinationPopupQueries`.
- Navigator controls and the list identifiers `reportNavigatorList`, `issueNavigatorList`, and `testNavigatorList`. Rows are read as `AXStaticText`.
- The test run control title: `Run {testName}`, `Run {testName}()`, or `{testName}`.
- Signing & Capabilities and the Team popup.
- `Xcode > Settings…` (and older `Preferences…`) and the Accounts, Components, and Intelligence tabs.
- Window > Organizer, Archives, Distribute App, and Notarize.
- Trust, Replace, and Revert button titles. `macui xcode confirm` only presses those three.
- Simulator names as destination-popup descendants whose titles contain "Simulator".

`macui config allow-xcode-mcp-approval` is off by default and applies only to bundle `com.apple.dt.Xcode`. On a Mac, with it enabled, a `macui press` on the MCP Allow button should write `~/Library/Application Support/macui/xcode-mcp-approval-audit.log` and then a build can proceed. With it off, that press exits 3. A menu while the sheet is open stays blocked either way. A password prompt, a Keychain dialog, and a System Settings privacy pane stay blocked with the opt-in on.
