# Safety policy

This is the complete block policy for `macui`. The decision lives in one file. A block prints the rule, the app, the element, and the reason on stderr, then the process exits 3. There is no override flag.

Source of the rule table: [`Sources/MacUIKit/Safety/SafetyGuard.swift`](Sources/MacUIKit/Safety/SafetyGuard.swift) lines 325–369.

Print the same table from the binary:

```bash
macui safety-rules
macui safety-rules --pretty
```

`safety-rules` only reads the catalogs in that file and prints them. It does not inspect apps and it does not decide a live action.

## Contract

| Fact | Where |
| --- | --- |
| File header: this file is the only block decision, and it does not sleep, open a network connection, draw random numbers, or offer an override | `SafetyGuard.swift` 1–14 |
| The only block list, first match wins | `rules` at 328–369 |
| The only decision loop: walk `rules`, return the first match, otherwise allow | `evaluate` 371–381 |
| Stderr text: rule, action, app, bundle, process, role, title, why, `exit: 3` | `blockMessage` 383–402 |
| Write that text and throw. No other branch | `enforce` 404–426, `writeStderr` 428–431 |
| Exit code constant | `SafetyBlockedError.exitCode` at 826 |
| Printed catalogs (JSON and `--pretty`) | `rulesDocument` 445–474, `rulesPlainText` 476–514 |
| Tests of the table, the matchers, the stderr text, and a source audit | [`Tests/MacUIKitTests/SafetyGuardTests.swift`](Tests/MacUIKitTests/SafetyGuardTests.swift) |

`evaluate` is this loop and nothing else:

```372:380:Sources/MacUIKit/Safety/SafetyGuard.swift
    public static func evaluate(_ context: SafetyContext) -> SafetyDecision {
        for rule in rules {
            if let detail = rule.matches(context) {
                let why = detail.isEmpty ? rule.why : "\(rule.why) \(detail)"
                return .block(rule: rule.name, why: why)
            }
        }
        return .allow
    }
```

Matchers return a detail built from catalog phrases, process signatures, container kinds, and the target role. They do not copy container text, typed values, or secure-field contents into the message (`SafetyGuard.swift` 516–521).

## Call sites

Mutating actions call `SafetyGuard.enforce` once, after the target has been read and before the backend changes anything. The comment on each call names the action.

| Action | Call | Lines |
| --- | --- | --- |
| press | `SafetyGuard.enforce` | [`UIDriver.swift`](Sources/MacUIKit/Driver/UIDriver.swift) 29–39, call at 32 |
| set-value | `SafetyGuard.enforce` | `UIDriver.swift` 42–52, call at 45 |
| focus | `SafetyGuard.enforce` | `UIDriver.swift` 55–65, call at 58 |
| menu | `SafetyGuard.enforce` | `UIDriver.swift` 68–76, call at 74 |
| key | `SafetyGuard.enforce` | `UIDriver.swift` 79–87, call at 84 |

`ScriptRunner` does not apply a second policy. It calls `UIDriver`, and the comment at `ScriptRunner.swift` 145–146 says so. `macui run` stops on the first failure. A block exits 3 and later steps are not run.

Read-only commands do not call `enforce`: `apps`, `tree`, `find`, `wait`, `screenshot`, `permissions`, `safety-rules`, `help`, `version`.

Two helpers in the same file are used while building the snapshot the call site reads. They do not block, sleep, skip, or change an allowed action:

- `SafetyGuard.redact` at `UIDriver.swift` 211, defined at `SafetyGuard.swift` 107–115. It clears a secure field's value.
- Tree construction asks `SafetyGuard` for container kind, evidence text, and the scrubbed value: `TreeBuilder.swift` 104–106, 116, 184, 216, 231, and 316. Those calls classify roles and drop values. The block decision is still the five `enforce` calls.

`Models.swift` 120 compares a role with `SafetyGuard.secureTextFieldRole` when it builds a `SafetyContext`. It does not decide.

## What a block looks like

```
macui: blocked by safety rule <rule>
action: <press|set-value|key|focus|menu>
app: <app name> (<bundle id or "no bundle id">) process <process name>
element: <role> "<title or label>"
why: <rule why, plus the catalog phrase or process that matched>
exit: 3
A human must perform this interaction. macui will not click, type, or send keys here. There is no override flag.
```

The command's JSON error, when stdout is JSON, has `"ok": false`, `"blocked": true`, and `"exitCode": 3`. The action is not performed. A disabled control is checked only after `enforce`, so a disabled secure field still exits 3.

## Rule table

First match wins. The comments and strings below are the table at `SafetyGuard.swift` 328–369.

### 1. `secureTextField` — lines 329–336

Blocks: Press, set-value, key, focus, and menu when the target element is an `AXSecureTextField` or is marked secure. This is the password or other credential field itself.

Does not block: Read-only inspection (`apps`, `tree`, `find`, `wait`, `screenshot`, `permissions`). The field value is removed from inspection output. A sibling control in the same window, such as a Run button beside a password field, is not blocked by this rule. A keystroke is blocked by this rule only when the focused element is the secure field.

Why: The target is a secure text field. Credential fields cannot be typed, pressed, or focused by macui.

Matcher: `matchSecureTextField` 523–528.

### 2. `systemAuthProcess` — lines 337–344

Blocks: Every mutating action whose process name or bundle id is on the always-blocked auth process list (SecurityAgent, coreautha, CoreAuthUI, universalAccessAuthWarn, tccd, authorizationhost, LocalAuthentication UI, AuthenticationServicesAgent, loginwindow). UserNotificationCenter is blocked when the target container is a sheet, dialog, or system dialog, when that container's text contains an approval or permission phrase, or, for key and menu, when another such dialog is open.

Does not block: Read-only inspection of those processes. An ordinary UserNotificationCenter window that is not a sheet or dialog and whose text contains none of the approval or permission phrases. Any process that is not on the two lists.

Why: The target process hosts authentication, TCC, or system permission UI.

Matcher: `matchSystemAuthProcess` 530–547. The lists are `alwaysBlockedAuthProcesses` 160–211 and `userNotificationCenterHosts` 216–222. Identity match is case-insensitive and exact on process name, app name, or bundle id (`identityMatches` 626–639). `SecurityAgentHelper` does not match `SecurityAgent`.

### 3. `privacySettingsPane` — lines 345–352

Blocks: Mutating actions in System Settings or System Preferences when the window title, another open window title, or the target's own title, label, or identifier matches the privacy pane marker list.

Does not block: Other System Settings panes such as General, Desktop, Displays, Sound, and Wallpaper. The same words in any other application. Read-only inspection of Privacy & Security. The separate Passwords settings pane is not in this list; a secure field there is still covered by `secureTextField`.

Why: The target is a System Settings Privacy & Security pane.

Matcher: `matchPrivacySettingsPane` 549–566. App identity is `systemSettingsBundles` / `systemSettingsNames` at 152–153. Markers are `privacyPaneMarkers` 283–314. Long markers are substrings. Short pane names (`Accessibility`, `Camera`, `Microphone`, `Bluetooth`, `Contacts`, `Calendars`, `Reminders`, `Photos`, `Automation`, `Home`, `FileVault`) match only as a whole line, so a sentence that mentions the word does not match.

### 4. `keychainPrompt` — lines 353–360

Blocks: Mutating actions when the container text, or another open dialog supplied for key or menu, contains a keychain prompt phrase. Also blocks every mutating action whose own container is a sheet or dialog in Keychain Access, and blocks key and menu while any Keychain Access sheet or dialog is open.

Does not block: Buttons in the main Keychain Access window. The word keychain by itself in an editor. Read-only inspection. Secure fields are covered by `secureTextField` even in the main window.

Why: The target is a Keychain prompt or a dialog in Keychain Access.

Matcher: `matchKeychainPrompt` 568–580. Phrases are `keychainPromptPhrases` 270–278. App identity is `keychainBundles` / `keychainNames` at 154–155.

### 5. `approvalDialog` — lines 361–368

Blocks: Mutating actions on a sheet, dialog, or system dialog whose text contains both an approval phrase and a permission-context phrase. For key and menu, other open dialogs in that app are judged the same way. Inside Xcode, a sheet or dialog whose text contains MCP or "model context protocol", or contains "agent" together with an approval phrase, is blocked even when the generic pair of lists would not both match. Key and menu also see other open Xcode dialogs.

Does not block: A button titled Allow in a normal window. A dialog that says Allow but has none of the permission-context phrases. A dialog that talks about access but uses none of the approval phrases (OK and Cancel are not approval phrases). An Xcode editor window, including a file whose name contains MCP. Read-only inspection. A press whose target sits outside the dialog is judged on that target; key and menu are the actions that also see other open dialogs.

Why: The target is an approval or permission dialog, including an Xcode agent or MCP approval prompt.

Matcher: `matchApprovalDialog` 582–595, with `approvalAndPermissionDetail` 599–605 and `xcodeAgentDetail` 607–624. Phrase lists: `approvalPhrases` 226–240, `permissionContextPhrases` 242–268, `xcodeDirectPhrases` 316–319, `xcodeAgentWord` 321–323. Xcode identity is `xcodeBundles` / `xcodeNames` at 150–151.

## Catalogs the matchers are allowed to use

These lists are exhaustive. Text that is not in them does not match. `macui safety-rules` prints every entry.

| Catalog | Lines |
| --- | --- |
| Container role to kind (`AXWindow`+`AXDialog`, `AXWindow`+`AXSystemDialog`, other `AXWindow`, `AXSheet`, `AXDialog`, `AXSystemDialog`, menu roles) | 123–146 |
| Roles whose value is eligible as evidence (`AXStaticText`, `AXButton`, `AXCheckBox`, `AXRadioButton`, `AXMenuItem`, `AXPopUpButton`, `AXLink`, `AXHeading`) | 28–37 |
| Secure-value drop | `scrubbedValue` 44–46, `redact` 107–115 |
| Phrase normalization: case, apostrophes `'’‘`´`, collapsed whitespace; modes `substring`, `wholeWord`, `exactLine` | 683–716 |

`AXTextField` and `AXTextArea` values are not evidence. A document that mentions "Allow" or "password" does not make the window an approval dialog. Standard windows contribute the window title plus the target's own fragment, not the whole subtree, so a System Settings sidebar that lists every pane does not mark every pane as Privacy & Security, and an Xcode editor is not scanned for MCP.

Press, set-value, and focus leave `otherDialogTexts` and `otherWindowTitles` empty (`SafetyContext` 769–774). Key and menu fill them (`UIDriver.swift` 228–254). A press on a control outside an open approval sheet is allowed by `approvalDialog`. A key or menu while that sheet is open is blocked.

## What this file does not do

Confirmed by reading `evaluate` / `enforce` and by `SafetyGuardTests.testSourceHasNoHiddenBehavior` and `testEvaluateBodyHasNoExtraConditionals`:

- No second conditional outside the rule loop. `enforce` switches on `.allow` and `.block` only.
- No network API: no `URLSession`, `URLRequest`, `NWConnection`, `CFSocket`, or `http://` / `https://` URL construction anywhere in `Sources/`.
- No randomness, and no sleep inside `SafetyGuard`. The only `Task.sleep` is the fixed 200ms `wait` poll in `UIDriver.swift` 103 (`MacUIDefaults.waitPollNanoseconds`).
- No telemetry.
- No flag that skips a rule. Unknown flags, including `--force`, are a usage error and exit 1. The action is not performed.
- No silent failure and no fake success. A block throws `SafetyBlockedError` after writing stderr. The backend method is not called.
- `permissions` calls `AXIsProcessTrusted` and `CGPreflightScreenCaptureAccess` only, in `PermissionProbe.swift`. It does not call `AXIsProcessTrustedWithOptions`, `kAXTrustedCheckOptionPrompt`, or `CGRequestScreenCaptureAccess`.

`MacUIDefaults` (`Sources/MacUIKit/Model/MacUIDefaults.swift`) sets tree depth, search depth, the node cap, the wait poll, and the overlay marker cap. `SafetyGuard` does not read those values. A truncated tree is reported. It is not a hidden skip of an allowed action.

## Limits of the policy

These are gaps in the lists above, not extra hidden rules:

- Wording that is not in the phrase lists is allowed. OK and Cancel alone are not approval phrases.
- A press or set-value whose target is outside a dialog does not see that dialog. Key and menu do.
- Privacy detection uses window titles and the target's own title, label, and identifier. It does not read the entire System Settings sidebar into the target's evidence.
- Xcode MCP and agent wording is judged only when the container is a sheet, dialog, or system dialog, or when key/menu sees another such dialog.
- If the app resolves but the element does not, the process-only context is enforced first (an auth process still exits 3) and the original error is thrown when the process is allowed (`UIDriver.swift` 143–206).
- An ambiguous query exits 1 and clicks nothing. That is a lookup error, not a safety rule.
- The accessibility tree is capped at depth 32 and 8000 nodes for actions. A control past the cap can be missed. The snapshot says it was truncated.
- Menu matching uses the menu item title. The title alone is not treated as dialog text.
- `apps` lists `activationPolicy == .regular` processes. `--app` also searches other running apps, so SecurityAgent can be named and then blocked.
