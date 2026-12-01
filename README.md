# macui

**Safety policy:** [SAFETY.md](SAFETY.md) lists every block rule, what each rule does not block, and the exact source lines. `macui safety-rules` prints the same table.

`macui` is a proof-of-concept tool for inspecting and driving native macOS app UI. The `macui` executable is a thin command line over the `MacUIKit` library. Logic that can be tested without AppKit (queries, paths, the safety classifier, and the script runner) is behind protocols. Accessibility, ScreenCaptureKit, and the SwiftUI demo compile only on macOS.

Swift 6. macOS 14 or later for the live backend. No third-party packages.

What comes next is in [ROADMAP.md](ROADMAP.md).

## Permissions

`macui` never prompts and never changes TCC. `permissions` only calls `AXIsProcessTrusted` and `CGPreflightScreenCaptureAccess`.

Before the live commands work, a person grants both capabilities to the program that launches the binary (Terminal, or `macui` itself if you run it outside Terminal):

1. System Settings → Privacy & Security → Accessibility. Turn on Terminal, or add it with +. `swift build --show-bin-path` prints the directory that contains the binary.
2. System Settings → Privacy & Security → Screen Recording. Turn on the same program. This is required for `screenshot` only.
3. Quit and reopen Terminal so the grant applies.

If macOS shows an approval dialog, leave it for a person. `macui` will refuse to click it. See [SAFETY.md](SAFETY.md).

## Build

On a Mac:

```bash
swift build
swift test
swift build --show-bin-path   # directory containing macui and, on macOS, MacUIDemo
```

On Linux, `swift test` builds the library, the CLI, and the tests. The macOS backend and the demo target are excluded from the package there. Live UI commands exit 2 with `requires macOS`. `safety-rules`, `help`, and `version` still run.

## Commands

JSON on stdout is the default. `--pretty` prints plain text. A safety refusal also prints a fixed message on stderr and exits 3. Exit codes: 0 success, 1 error, 2 needs macOS, 3 blocked by a safety rule.

```bash
macui apps
macui tree --app TextEdit --depth 4
macui find --app TextEdit --role AXButton --title Close
macui press --app TextEdit "AXWindow[0]/AXButton[0]"
macui set-value --app TextEdit --identifier nameField "Ada"
macui focus --app TextEdit --identifier nameField
macui menu --app TextEdit "File > New"
macui key --app TextEdit cmd+shift+k
macui wait --app TextEdit --identifier statusLabel --contains Ready --timeout 10
macui screenshot --app TextEdit --window "Untitled" -o shot.png --overlay
macui permissions
macui safety-rules
macui run Demo/demo-script.json
```

`--app` matches the app name, the process name, or the bundle id, case-insensitively and exactly. `apps` lists regular GUI apps. `--app` also searches other running processes, so a background auth UI can be named and then blocked.

Queries are `role=`, `title=`, `identifier=`, `label=`, and `contains=` as one string, or as the same flags. `contains` is case-insensitive over role, title, label, value, identifier, and help. Press, set-value, and focus require exactly one match. An ambiguous match exits 1 and clicks nothing.

Paths look like `AXApplication[0]/AXWindow[0]/AXButton[0]`. The index counts siblings of that role. A quoted title in a path is ignored. A suffix of the full path is enough.

`wait` polls every 200ms until an enabled match appears. The interval is fixed. Timeout 0 checks once and does not sleep.

`key` accepts modifiers in any order and prints them as `control`, `option`, `shift`, `command`, `function`. `cmd+shift+k` is `shift+command+k`.

## Scripts

`macui run script.json` runs steps in order and stops on the first failure. A blocked step exits 3. Later steps are omitted from the report.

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

Actions: `apps`, `tree`, `find`, `press`, `set`, `set-value`, `focus`, `menu`, `key`, `wait`, `screenshot`. Fields used by those actions: `app`, `query`, `value`, `timeout`, `output`, `overlay`, `depth`, `menu`, `keys`, `window`.

## Demo

`Demo/MacUIDemo` is a small SwiftUI app (macOS only): a name field, a password field, Run, Clear, and Show Prompt. Show Prompt opens a confirmation dialog that says the app would like to access the camera. File → New clears the form. Identifiers: `nameField`, `passwordField`, `runButton`, `clearButton`, `showPromptButton`, `statusLabel`.

```bash
swift run MacUIDemo
# in another terminal, after Accessibility is granted:
macui apps
macui run Demo/demo-script.json
macui run Demo/expect-blocked.json   # exits 3 on the password field; Run is not pressed
```

Click Show Prompt yourself and try to press Allow. That press must exit 3 under `approvalDialog`. Do not expect `macui` to dismiss it.

## Safety, short version

The only block decision is `SafetyGuard.evaluate` in `Sources/MacUIKit/Safety/SafetyGuard.swift`. `UIDriver` calls `SafetyGuard.enforce` once before press, set-value, focus, menu, and key. The five rules, in order, are `secureTextField`, `systemAuthProcess`, `privacySettingsPane`, `keychainPrompt`, and `approvalDialog`. Secure field values are removed from inspection output. Read-only commands are allowed. Nothing in the guard sleeps, contacts the network, or uses randomness. The full table, the catalogs, and the line ranges are in [SAFETY.md](SAFETY.md).

## Limits

- This is a proof of concept. The live Accessibility and ScreenCaptureKit code is not compiled or exercised by `swift test` on Linux.
- Screenshot overlay numbers are drawn from element frames. The Accessibility-to-image coordinate conversion is unverified on a Mac. Treat overlay positions as untrusted until you check them against a real capture.
- The action search reads at most 32 levels and 8000 nodes. A truncated tree is reported.
- Approval detection is the phrase lists in [SAFETY.md](SAFETY.md). Wording that is not on those lists is not blocked. OK and Cancel alone are not approval phrases.
- A press on a control outside an open dialog does not see that dialog. A key or a menu does.
- `screenshot` tries ScreenCaptureKit, then the deprecated `CGWindowListCreateImage` path. It never requests screen-recording permission itself.
