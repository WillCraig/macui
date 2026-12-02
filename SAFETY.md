# Safety policy

This is the complete block policy for `macui`. The decision lives in one file. A block prints the rule, the app, the element, and the reason on stderr, then the process exits 3. There is no override flag.

One local decision can allow a single press shape: the Allow or Always Allow button on an Xcode MCP or agent sheet whose bundle id is exactly `com.apple.dt.Xcode`. That decision is off unless `macui config allow-xcode-mcp-approval` has written it. It is not a way to skip a rule. Every other bundle, every auth or password prompt, every Keychain dialog, and every System Settings privacy pane stays blocked.

Source of the rule table: [`Sources/MacUIKit/Safety/SafetyGuard.swift`](Sources/MacUIKit/Safety/SafetyGuard.swift) lines 370–411.

Print the same table from the binary:

```bash
macui safety-rules
macui safety-rules --pretty
```

`safety-rules` only reads the catalogs in that file and prints them. It does not inspect apps and it does not decide a live action.

## Contract

| Fact | Where |
| --- | --- |
| File header: this file is the only block decision, and it does not sleep, open a network connection, draw random numbers, or offer an override. The only write is the Xcode MCP audit log after that press is already allowed | `SafetyGuard.swift` 1–19 |
| The only block list, first match wins | `rules` at 370–411 |
| The only decision loop: walk `rules`, return the first match, otherwise allow | `evaluate` 414–422 |
| Stderr text: rule, action, app, bundle, process, role, title, why, `exit: 3` | `blockMessage` 425–444 |
| On allow, append the audit line when the opt-in permitted the press. On block, write stderr and throw | `enforce` 447–469, `writeStderr` 471–474 |
| Exit code constant | `SafetyBlockedError.exitCode` at 952 |
| Printed catalogs (JSON and `--pretty`) | `rulesDocument` 488–519, `rulesPlainText` 521–561 |
| Tests of the table, the matchers, the stderr text, and a source audit | [`Tests/MacUIKitTests/SafetyGuardTests.swift`](Tests/MacUIKitTests/SafetyGuardTests.swift) |

`evaluate` is this loop and nothing else:

```swift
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

Matchers return a detail built from catalog phrases, process signatures, container kinds, and the target role. They do not copy container text, typed values, or secure-field contents into the message (`SafetyGuard.swift` 563–568). The audit log is the only place dialog text is written, and only for a press the opt-in already allowed.

## Call sites

Mutating actions call `SafetyGuard.enforce` once, after the target has been read and before the backend changes anything. The comment on each call names the action.

| Action | Call | Lines |
| --- | --- | --- |
| press | `SafetyGuard.enforce` | [`UIDriver.swift`](Sources/MacUIKit/Driver/UIDriver.swift) 32–43, call at 35 |
| set-value | `SafetyGuard.enforce` | `UIDriver.swift` 45–56, call at 48 |
| focus | `SafetyGuard.enforce` | `UIDriver.swift` 58–69, call at 61 |
| menu | `SafetyGuard.enforce` | `UIDriver.swift` 71–80, call at 77 |
| key | `SafetyGuard.enforce` | `UIDriver.swift` 82–90, call at 87 |

`ScriptRunner` does not apply a second policy. It calls `UIDriver`, and the comment at `ScriptRunner.swift` 145–146 says so. `macui run` stops on the first failure. A block exits 3 and later steps are not run.

Read-only commands do not call `enforce`: `apps`, `tree`, `find`, `wait`, `screenshot`, `permissions`, `safety-rules`, `help`, `version`.

Two helpers in the same file are used while building the snapshot the call site reads. They do not block, sleep, skip, or change an allowed action:

- `SafetyGuard.redact` at `UIDriver.swift` 214, defined at `SafetyGuard.swift` 113–122. It clears a secure field's value.
- Tree construction asks `SafetyGuard` for container kind, evidence text, and the scrubbed value: `TreeBuilder.swift` 118–120, 130, 198, 230, 245, and 330. Those calls classify roles and drop values. The block decision is still the five `enforce` calls.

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

First match wins. The comments and strings below are the table at `SafetyGuard.swift` 370–411.

### 1. `secureTextField` — lines 372–378

Blocks: Press, set-value, key, focus, and menu when the target element is an `AXSecureTextField` or is marked secure. This is the password or other credential field itself.

Does not block: Read-only inspection (`apps`, `tree`, `find`, `wait`, `screenshot`, `permissions`). The field value is removed from inspection output. A sibling control in the same window, such as a Run button beside a password field, is not blocked by this rule. A keystroke is blocked by this rule only when the focused element is the secure field.

Why: The target is a secure text field. Credential fields cannot be typed, pressed, or focused by macui.

Matcher: `matchSecureTextField` 570–575.

### 2. `systemAuthProcess` — lines 380–386

Blocks: Every mutating action whose process name or bundle id is on the always-blocked auth process list (SecurityAgent, coreautha, CoreAuthUI, universalAccessAuthWarn, tccd, authorizationhost, LocalAuthentication UI, AuthenticationServicesAgent, loginwindow). UserNotificationCenter is blocked when the target container is a sheet, dialog, or system dialog, when that container's text contains an approval or permission phrase, or, for key and menu, when another such dialog is open.

Does not block: Read-only inspection of those processes. An ordinary UserNotificationCenter window that is not a sheet or dialog and whose text contains none of the approval or permission phrases. Any process that is not on the two lists.

Why: The target process hosts authentication, TCC, or system permission UI.

Matcher: `matchSystemAuthProcess` 577–594. The lists are `alwaysBlockedAuthProcesses` 166–217 and `userNotificationCenterHosts` 222–228. Identity match is case-insensitive and exact on process name, app name, or bundle id (`identityMatches` 740–753). `SecurityAgentHelper` does not match `SecurityAgent`.

### 3. `privacySettingsPane` — lines 388–394

Blocks: Mutating actions in System Settings or System Preferences when the window title, another open window title, or the target's own title, label, or identifier matches the privacy pane marker list.

Does not block: Other System Settings panes such as General, Desktop, Displays, Sound, and Wallpaper. The same words in any other application. Read-only inspection of Privacy & Security. The separate Passwords settings pane is not in this list; a secure field there is still covered by `secureTextField`.

Why: The target is a System Settings Privacy & Security pane.

Matcher: `matchPrivacySettingsPane` 596–613. App identity is `systemSettingsBundles` / `systemSettingsNames` at 158–159. Markers are `privacyPaneMarkers` 289–320. Long markers are substrings. Short pane names (`Accessibility`, `Camera`, `Microphone`, `Bluetooth`, `Contacts`, `Calendars`, `Reminders`, `Photos`, `Automation`, `Home`, `FileVault`) match only as a whole line, so a sentence that mentions the word does not match.

### 4. `keychainPrompt` — lines 396–402

Blocks: Mutating actions when the container text, or another open dialog supplied for key or menu, contains a keychain prompt phrase. Also blocks every mutating action whose own container is a sheet or dialog in Keychain Access, and blocks key and menu while any Keychain Access sheet or dialog is open.

Does not block: Buttons in the main Keychain Access window. The word keychain by itself in an editor. Read-only inspection. Secure fields are covered by `secureTextField` even in the main window.

Why: The target is a Keychain prompt or a dialog in Keychain Access.

Matcher: `matchKeychainPrompt` 615–627. Phrases are `keychainPromptPhrases` 276–284. App identity is `keychainBundles` / `keychainNames` at 160–161.

### 5. `approvalDialog` — lines 404–410

Blocks: Mutating actions on a sheet, dialog, or system dialog whose text contains both an approval phrase and a permission-context phrase. For key and menu, other open dialogs in that app are judged the same way. Inside Xcode, a sheet or dialog whose text contains MCP or "model context protocol", or contains "agent" together with an approval phrase, is blocked even when the generic pair of lists would not both match. Key and menu also see other open Xcode dialogs. The Xcode MCP or agent case stays blocked unless the local opt-in is enabled. The opt-in is off by default.

Does not block: A button titled Allow in a normal window. A dialog that says Allow but has none of the permission-context phrases. A dialog that talks about access but uses none of the approval phrases (OK and Cancel are not approval phrases). An Xcode editor window, including a file whose name contains MCP. Read-only inspection. A press whose target sits outside the dialog is judged on that target; key and menu are the actions that also see other open dialogs. With the local opt-in enabled, a press on an Allow or Always Allow button in an MCP or agent sheet whose bundle id is `com.apple.dt.Xcode`, when that sheet is not a password, authentication, privacy, keychain, or other permission prompt. The opt-in does not allow other bundles, other actions, System Settings, auth processes, or Keychain dialogs.

Why: The target is an approval or permission dialog, including an Xcode agent or MCP approval prompt.

Matcher: `matchApprovalDialog` 629–645. It returns no match only from `xcodeMCPApprovalPressPermitted` 683–692. That function requires every one of these: the context flag is on, the action is press, the bundle id is exactly `com.apple.dt.Xcode` (`isExactXcodeBundle` 676–680, not a prefix and not the app name alone), the container is a sheet, dialog, or system dialog, the role is `AXButton`, `AXCheckBox`, `AXRadioButton`, `AXPopUpButton`, or `AXLink`, and the title or label is exactly Allow or Always Allow (`isXcodeMCPAllowButton` 694–706). Don't Allow stays blocked. The container text must not match `xcodeMCPApprovalBlockedMarkers` 334–355 or `keychainPromptPhrases`. The same `xcodeAgentDetail` 657–674 that would have blocked the sheet still has to match, so an ordinary Xcode dialog is not opened up.

`UIDriver` copies the flag from `SafetySession` at the five `enforce` calls. The session comes from [`XcodeMCPApprovalStore.swift`](Sources/MacUIKit/Safety/XcodeMCPApprovalStore.swift). A missing file, a wrong `kind`, `enabled: false`, or any bundle other than `com.apple.dt.Xcode` means the flag is off. An explicit driver keeps its own session and does not read the file.

```bash
macui config allow-xcode-mcp-approval enable --bundle com.apple.dt.Xcode [--caller name]
macui config allow-xcode-mcp-approval disable [--caller name]
macui config allow-xcode-mcp-approval status
```

`enable --bundle` with any other bundle exits 1 and writes nothing. The decision file is `~/Library/Application Support/macui/xcode-mcp-approval.json`. Each allowed press appends one JSON line to `xcode-mcp-approval-audit.log` in that directory: timestamp, dialog text, caller, bundle id, action, title, and `decision` `allow-xcode-mcp-approval` (`auditPermittedXcodeMCPApproval` 715–738). If the audit path is missing or the write fails, `enforce` throws and the press is not performed. Dialog text is not copied into the block `why`.

`macui xcode build` and `macui xcode test` do not press Allow. A menu while the MCP sheet is still open stays blocked. The press that dismisses the sheet is a separate `macui press`, and it is the action the opt-in can allow.

Phrase lists: `approvalPhrases` 232–246, `permissionContextPhrases` 248–274, `xcodeDirectPhrases` 322–325, `xcodeAgentWord` 327–329. Xcode identity is `xcodeBundles` / `xcodeNames` at 156–157.

## Catalogs the matchers are allowed to use

These lists are exhaustive. Text that is not in them does not match. `macui safety-rules` prints every entry.

| Catalog | Lines |
| --- | --- |
| Container role to kind (`AXWindow`+`AXDialog`, `AXWindow`+`AXSystemDialog`, other `AXWindow`, `AXSheet`, `AXDialog`, `AXSystemDialog`, menu roles) | 129–140 |
| Roles whose value is eligible as evidence (`AXStaticText`, `AXButton`, `AXCheckBox`, `AXRadioButton`, `AXMenuItem`, `AXPopUpButton`, `AXLink`, `AXHeading`) | 34–43 |
| Secure-value drop | `scrubbedValue` 50–52, `redact` 113–122 |
| Xcode MCP opt-in still blocks (password, authentication, privacy, keychain, TCC-style access) | `xcodeMCPApprovalBlockedMarkers` 334–355 |
| Phrase normalization: case, apostrophes `'’‘`´`, collapsed whitespace; modes `substring`, `wholeWord`, `exactLine` | 808–831 |

`AXTextField` and `AXTextArea` values are not evidence. A document that mentions "Allow" or "password" does not make the window an approval dialog. Standard windows contribute the window title plus the target's own fragment, not the whole subtree, so a System Settings sidebar that lists every pane does not mark every pane as Privacy & Security, and an Xcode editor is not scanned for MCP.

Press, set-value, and focus leave `otherDialogTexts` and `otherWindowTitles` empty (`SafetyContext` 883–888). Key and menu fill them (`UIDriver.swift` 231–257). A press on a control outside an open approval sheet is allowed by `approvalDialog`. A key or menu while that sheet is open is blocked. The Xcode MCP opt-in does not change that: it applies only when the pressed element itself is the Allow button inside the sheet.

## What this file does not do

Confirmed by reading `evaluate` / `enforce` and by `SafetyGuardTests.testSourceHasNoHiddenBehavior` and `testEvaluateBodyHasNoExtraConditionals`:

- No second conditional outside the rule loop. `enforce` switches on `.allow` and `.block` only. The allow branch calls `auditPermittedXcodeMCPApproval`, which returns immediately unless the opt-in already permitted that press.
- No network API: no `URLSession`, `URLRequest`, `NWConnection`, `CFSocket`, or `http://` / `https://` URL construction anywhere in `Sources/`.
- No randomness, and no sleep inside `SafetyGuard`. The only `Task.sleep` is the fixed 200ms `wait` poll in `UIDriver.swift` 106 (`MacUIDefaults.waitPollNanoseconds`).
- No telemetry. The audit log is a local file written only after an allowed Xcode MCP press.
- No flag that skips a rule. Unknown flags, including `--force`, are a usage error and exit 1. The action is not performed. `allow-xcode-mcp-approval` stores a decision for one press shape. It does not skip `evaluate`.
- No silent failure and no fake success. A block throws `SafetyBlockedError` after writing stderr. The backend method is not called.
- `permissions` calls `AXIsProcessTrusted` and `CGPreflightScreenCaptureAccess` only, in `PermissionProbe.swift`. It does not call `AXIsProcessTrustedWithOptions`, `kAXTrustedCheckOptionPrompt`, or `CGRequestScreenCaptureAccess`.

`MacUIDefaults` (`Sources/MacUIKit/Model/MacUIDefaults.swift`) sets tree depth, search depth, the node cap, the wait poll, and the overlay marker cap. `SafetyGuard` does not read those values. A truncated tree is reported. It is not a hidden skip of an allowed action.

## Limits of the policy

These are gaps in the lists above, not extra hidden rules:

- Wording that is not in the phrase lists is allowed. OK and Cancel alone are not approval phrases.
- A press or set-value whose target is outside a dialog does not see that dialog. Key and menu do.
- Privacy detection uses window titles and the target's own title, label, and identifier. It does not read the entire System Settings sidebar into the target's evidence.
- Xcode MCP and agent wording is judged only when the container is a sheet, dialog, or system dialog, or when key/menu sees another such dialog.
- If the app resolves but the element does not, the process-only context is enforced first (an auth process still exits 3) and the original error is thrown when the process is allowed (`UIDriver.swift` 146–216).
- The Xcode MCP opt-in does not cover a sheet that also asks for a password, a keychain item, Touch ID, privacy access, or control of the computer. Those markers stay blocked with the flag on.
- An ambiguous query exits 1 and clicks nothing. That is a lookup error, not a safety rule.
- The accessibility tree is capped at depth 32 and 8000 nodes for actions. A control past the cap can be missed. The snapshot says it was truncated.
- Menu matching uses the menu item title. The title alone is not treated as dialog text.
- `apps` lists `activationPolicy == .regular` processes. `--app` also searches other running apps, so SecurityAgent can be named and then blocked.
