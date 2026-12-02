# macui

`macui` is a command-line tool that inspects and drives the UI of native macOS apps through the Accessibility API, so a person or an agent can read an app's window tree, press controls, type into fields, walk menus, post keystrokes, wait for state, and capture screenshots with numbered overlay boxes. It is built for people scripting or testing Mac apps who want an auditable safety layer: it refuses password fields, authentication prompts, Keychain dialogs, System Settings privacy panes, and permission "Allow" dialogs, with no override flag.

**Platform:** macOS 14 or later, Swift 6. **Install:** build from source with SwiftPM (there are no release binaries yet). **Status:** 0.1.0, proof of concept. The logic, safety policy, and CLI are covered by tests; the live Accessibility and ScreenCaptureKit backend has not yet been verified on a Mac.

Safety policy: [SAFETY.md](SAFETY.md) lists every block rule, what each rule does not block, and the exact source lines.

## Features

`macui` is a thin CLI over the `MacUIKit` library. Queries, paths, safety classification, and the script runner are protocol-backed and testable without AppKit; the real backend compiles only on macOS.

### Inspect

- **List running apps** with app name, bundle id, pid, and process name (`apps`), covering regular GUI apps. `--app` also resolves other running processes by name, bundle id, or process name, so an auth UI can be named and then blocked.
- **Read the accessibility tree** to a chosen depth, with stable `AXRole[index]` paths per sibling role, plus title, label, value, identifier, help, enabled, focused, frame, and a truncation flag (`tree`).
- **Find elements** by exact role, title, identifier, or label, or by case-insensitive free text across role/title/label/value/identifier/help (`find`).
- **See container context**: every node reports whether it sits in a window, sheet, dialog, system dialog, or menu, which is what the safety rules evaluate.
- **Check permissions without prompting**: reads Accessibility and Screen Recording grant state, always reports `promptsOrModifiesTCC: false`, and prints the System Settings steps (`permissions`).

### Drive

- **Press a control** by path or query (`press`).
- **Set a field's value** (`set-value`).
- **Move keyboard focus** to a control (`focus`).
- **Walk a menu path** such as `"File > New"`, matching titles case-insensitively and ignoring an ellipsis (`menu`).
- **Post a key combo to one app**, with `cmd`/`opt`/`ctrl`/`shift`/`fn` aliases, named keys, F1–F12, and letters or digits (`key`). Modifiers are printed in a canonical order, so `cmd+shift+k` reports `shift+command+k`.
- **Wait for an element** to appear and be enabled, polling on a fixed 200 ms interval until a timeout (`wait`). Timeout `0` checks once without sleeping.
- **Exactly-one-match rule** for `press`, `set-value`, and `focus`: an ambiguous query exits 1 and changes nothing.

### Screenshots

- **Capture a window, an app's windows, or the display** to PNG (`screenshot`). Uses ScreenCaptureKit, then falls back to the deprecated `CGWindowListCreateImage` path, and reports which backend ran.
- **Numbered overlay boxes** for vision models (`--overlay`), drawn from element frames and capped at 100 markers with an explicit truncation flag alongside the marker list.

### Scripts

- **Run a JSON script** of steps in order (`run`), stopping at the first failure and reporting per-step status, paths, and the safety rule that blocked a step. Actions: `apps`, `tree`, `find`, `press`, `set`, `set-value`, `focus`, `menu`, `key`, `wait`, `screenshot`.

### Safety

- **Five ordered block rules**, first match wins: `secureTextField`, `systemAuthProcess`, `privacySettingsPane`, `keychainPrompt`, `approvalDialog` (including Xcode agent and MCP approval sheets).
- **One enforcement point**: the safety guard is called once per mutating action, after the target is read and before the backend changes anything.
- **Secure values are dropped** from all inspection and JSON output, and typed values never appear in error text.
- **Catalog dump**: `safety-rules` prints the rule table, process lists, and phrase lists in JSON or plain text, matching [SAFETY.md](SAFETY.md).
- **No override, no network, no randomness**: there is no bypass flag, `--force` is a usage error, and the guard does not sleep, contact the network, or draw random numbers.

### Output and library

- **JSON on stdout by default**, with `--pretty` for plain text. Exit codes: `0` success, `1` error, `2` needs macOS, `3` blocked by a safety rule, `4` an Xcode navigator row reports a failure.
- **`MacUIKit` library** with a mockable `AXBackend` protocol and a `MockAXBackend` fixture backend, so driver and script behaviour can be tested on Linux.
- **`MacUIDemo`** fixture app (macOS only) with a name field, password field, Run, Clear, and a camera-access prompt, used to demonstrate both allowed and refused actions.

## Quick user guide

### 1. Build and grant permissions

```bash
swift build
swift build --show-bin-path   # directory containing the macui binary
```

`macui` never prompts for permission and never changes TCC. Grant both capabilities to the program that launches the binary (Terminal, or `macui` itself if you run it outside Terminal):

1. System Settings → Privacy & Security → **Accessibility**. Turn on Terminal, or add it with **+**.
2. System Settings → Privacy & Security → **Screen Recording**. Turn on the same program. Needed for `screenshot` only.
3. Quit and reopen Terminal so the grant applies.

```bash
macui permissions            # accessibility: granted, screen recording: granted
macui help                   # every command and flag
```

If macOS shows its own approval dialog, leave it for a person: `macui` will refuse to click it.

### 2. See what is running and read a window tree

```bash
macui apps
macui tree --app TextEdit --depth 4
```

`--app` matches the app name, the process name, or the bundle id, case-insensitively and exactly. `tree` defaults to depth 6.

### 3. Find an element

```bash
macui find --app TextEdit --role AXButton --title Close
macui find --app TextEdit --identifier nameField
macui find --app TextEdit "role=AXButton contains=Save"
```

Query keys are `role`, `title`, `identifier`, `label`, and `contains`, either as one string or as separate flags. Paths look like `AXApplication[0]/AXWindow[0]/AXButton[0]`; a suffix of the full path is enough, and a quoted title in a path is ignored.

### 4. Press, type, and focus

```bash
macui press --app TextEdit "AXWindow[0]/AXButton[0]"
macui set-value --app TextEdit --identifier nameField "Ada"
macui focus --app TextEdit --identifier nameField
```

Each of these needs exactly one match.

### 5. Use menus and keystrokes

```bash
macui menu --app TextEdit "File > New"
macui key --app TextEdit cmd+shift+k
```

`key` accepts modifiers in any order and posts to the named app's process.

### 6. Wait for state

```bash
macui wait --app TextEdit --identifier statusLabel --contains Ready --timeout 10
```

Polls every 200 ms, then exits 1 on timeout.

### 7. Take a numbered screenshot

```bash
macui screenshot --app TextEdit --window "Untitled" -o shot.png --overlay
```

`--overlay` needs `--app` so element frames can be read. The JSON result lists each marker's number, path, role, title, and frame.

### 8. Script a flow

```bash
macui run Demo/demo-script.json
```

A script has a name and ordered steps; the first failure stops the run and later steps are omitted from the report.

```json
{
  "name": "Drive MacUI Demo",
  "steps": [
    { "action": "set-value", "app": "MacUIDemo", "query": "identifier=nameField", "value": "Ada" },
    { "action": "press", "app": "MacUIDemo", "query": "role=AXButton title=Run" },
    { "action": "wait", "app": "MacUIDemo", "query": "identifier=statusLabel contains=Ready", "timeout": 10 }
  ]
}
```

Step fields: `action`, `app`, `query`, `value`, `timeout`, `output`, `overlay`, `depth`, `menu`, `keys`, `window`.

### 9. Try the demo app and a refusal

```bash
swift run MacUIDemo
# in another terminal, after Accessibility is granted:
macui run Demo/demo-script.json
macui run Demo/expect-blocked.json   # exits 3 on the password field; Run is not pressed
```

`Demo/MacUIDemo` has identifiers `nameField`, `passwordField`, `runButton`, `clearButton`, `showPromptButton`, and `statusLabel`. Run writes `Ready` after a name; File → New clears the form. Click **Show Prompt** yourself, then try to press its Allow button: that press must exit 3 under `approvalDialog`.

```bash
macui press --app MacUIDemo --title Allow
```

### 10. Drive Xcode (opt-in Allow press)

`macui xcode` drives Xcode through the same `UIDriver` and `ScriptRunner` as the other commands. The accessibility queries are a contract exercised by the mock tree. Confirm them on a live Mac before trusting a toolbar or navigator click. The checklist is in [ROADMAP.md](ROADMAP.md).

```bash
macui xcode scheme --select App
macui xcode destination --select "My Mac"
macui xcode simulator
macui xcode simulator --select "iPhone 16 Simulator"
macui xcode build [--scheme App] [--destination "iPhone 16 Simulator"]
macui xcode run [--scheme App] [--destination "My Mac"]
macui xcode test [--only-testing MyAppTests/MyClass/testFoo] [--until-failure 5]
macui xcode stop
macui xcode product clean
macui xcode results [--navigator report|issue|test]
macui xcode signing [--team "Personal Team"]
macui xcode settings --tab accounts|components|intelligence
macui xcode organizer archive|distribute|notarize
macui xcode confirm trust|replace|revert
```

`--until-failure N` requires `--only-testing` and `N >= 1`. It presses the run control for that test up to N times and stops when a row for that test fails. Exit 4 means the navigator reported a failure. Exit 0 means every attempt passed. `xcode build` and `xcode test` do not press Allow.

Xcode MCP and agent Allow sheets stay blocked unless a local decision says otherwise. The decision is off by default, accepts only bundle `com.apple.dt.Xcode`, and is stored in `~/Library/Application Support/macui/xcode-mcp-approval.json`. Each allowed press is appended to `xcode-mcp-approval-audit.log` beside it. System Settings, auth and password prompts, Keychain dialogs, and every other bundle stay blocked.

```bash
macui config allow-xcode-mcp-approval enable --bundle com.apple.dt.Xcode [--caller name]
macui config allow-xcode-mcp-approval disable [--caller name]
macui config allow-xcode-mcp-approval status
```

Exit codes: 0 success, 1 error, 2 needs macOS, 3 blocked by a safety rule, 4 (`xcode build`, `xcode test`, `xcode results`) a navigator row reports a failure.

## Building and testing

Requires Swift 6 and, for the live backend and demo, macOS 14 or later. There are no third-party packages.

```bash
swift build
swift test
swift build --show-bin-path    # contains macui, and on macOS MacUIDemo
```

Test classes and filters:

```bash
swift test --filter LogicTests             # paths, queries, tree building, keys, menus, overlay math, scripts, CLI
swift test --filter SafetyGuardTests       # rule table, matchers, stderr text, source audit, driver enforcement
swift test --filter XcodeAutomationTests   # Xcode commands, the MCP opt-in, and the audit log
```

On macOS only:

```bash
swift run MacUIDemo                    # the fixture app
```

On Linux, `swift test` builds and tests the library, the CLI, and the test suite; the macOS backend and the `MacUIDemo` target are excluded from the package, `swift run MacUIDemo` reports no such product, and live commands exit 2 with `requires macOS`. `help`, `version`, and `safety-rules` run normally; `permissions` prints the instructions and reports both grants as `unavailable` with exit 2.

CI is [`.github/workflows/ci.yml`](.github/workflows/ci.yml): `swift build` and `swift test` on `macos-latest` and `ubuntu-24.04` with Swift 6.2, on GitHub-hosted runners only. `ubuntu-latest` is 26.04, which the Swift setup action cannot install on.

## Safety, short version

The only block decision is `SafetyGuard.evaluate` in [`Sources/MacUIKit/Safety/SafetyGuard.swift`](Sources/MacUIKit/Safety/SafetyGuard.swift). `UIDriver` calls `SafetyGuard.enforce` once before press, set-value, focus, menu, and key; read-only commands are always allowed. The five rules, in order, are `secureTextField`, `systemAuthProcess`, `privacySettingsPane`, `keychainPrompt`, and `approvalDialog`. Secure field values are removed from inspection output. A local decision can allow one press on Xcode's MCP or agent Allow button, and only for bundle `com.apple.dt.Xcode`; it is off by default. The full table, the catalogs, and the line ranges are in [SAFETY.md](SAFETY.md).

## Limits

- This is a proof of concept. The live Accessibility and ScreenCaptureKit code is not compiled or exercised by `swift test` on Linux.
- Screenshot overlay numbers are drawn from element frames. The Accessibility-to-image coordinate conversion is unverified on a Mac; treat overlay positions as untrusted until checked against a real capture.
- The action search reads at most 32 levels and 8000 nodes. A truncated tree is reported.
- Approval detection is the phrase lists in [SAFETY.md](SAFETY.md). Wording that is not on those lists is not blocked; OK and Cancel alone are not approval phrases.
- A press on a control outside an open dialog does not see that dialog. A key or a menu does.
- `screenshot` tries ScreenCaptureKit, then the deprecated `CGWindowListCreateImage` path. It never requests screen-recording permission itself.

## Planned work

Planned work: see [ROADMAP.md](ROADMAP.md).
