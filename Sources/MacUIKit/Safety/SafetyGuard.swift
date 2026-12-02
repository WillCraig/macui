import Foundation

/// Safety policy for macui.
///
/// This file is the only place that decides whether a mutating action is refused,
/// which element values are redacted, and which strings are eligible as evidence.
/// `UIDriver` calls `SafetyGuard.enforce` once immediately before each mutating
/// action. Nothing in this file sleeps, opens a network connection, draws random
/// numbers, or provides an override flag. The only write is the Xcode MCP
/// approval audit log, and only after the opt-in has already allowed that press.
///
/// Rules are the `rules` table. `evaluate` walks that table in order and stops
/// at the first match. Phrases, process names, and pane markers below are
/// exhaustive: text that is not in those lists does not match.
///
/// The Xcode MCP opt-in is not an override flag and it is off unless the caller
/// copies a local decision into `SafetyContext`. `matchApprovalDialog` is the
/// only matcher that reads it, and only for a press on the Allow button of an
/// MCP or agent sheet in bundle `com.apple.dt.Xcode`.
public enum SafetyGuard {
    // MARK: - Names

    public static let secureTextFieldRole = "AXSecureTextField"

    /// Mutating actions. Read-only commands never call `enforce`.
    public static let mutatingActions = MutatingAction.allCases

    // MARK: - Evidence

    /// Values are copied into inspection text only for roles in this list.
    /// `AXSecureTextField`, `AXTextField`, and `AXTextArea` are absent on purpose:
    /// field contents are user data, and secure values are credentials.
    /// Titles, labels, help, and identifiers are still included.
    public static let rolesWhoseValueIsIncluded: [String] = [
        "AXStaticText",
        "AXButton",
        "AXCheckBox",
        "AXRadioButton",
        "AXMenuItem",
        "AXPopUpButton",
        "AXLink",
        "AXHeading",
    ]

    public static func isSecureElement(role: String, secureFlag: Bool) -> Bool {
        secureFlag || role == secureTextFieldRole
    }

    /// Drops a secure field's value before it is stored on a snapshot.
    public static func scrubbedValue(role: String, secureFlag: Bool, value: String?) -> String? {
        isSecureElement(role: role, secureFlag: secureFlag) ? nil : value
    }

    public static func evidenceFragment(
        role: String,
        subrole: String?,
        title: String?,
        label: String?,
        value: String?,
        help: String?,
        identifier: String?,
        secureFlag: Bool
    ) -> String {
        _ = subrole
        var parts: [String] = []
        func add(_ text: String?) {
            guard let text, !text.isEmpty else { return }
            if !parts.contains(text) {
                parts.append(text)
            }
        }
        add(title)
        add(label)
        add(help)
        add(identifier)
        if !isSecureElement(role: role, secureFlag: secureFlag),
           rolesWhoseValueIsIncluded.contains(role) {
            add(value)
        }
        return parts.joined(separator: "\n")
    }

    public static func evidenceFragment(from raw: RawElement) -> String {
        evidenceFragment(
            role: raw.role,
            subrole: raw.subrole,
            title: raw.title,
            label: raw.label,
            value: raw.value,
            help: raw.help,
            identifier: raw.identifier,
            secureFlag: raw.secure
        )
    }

    /// Joins eligible evidence from a dialog subtree. Secure values and text-area
    /// contents are not included, because `evidenceFragment` drops them.
    public static func aggregateEvidence(_ raw: RawElement) -> String {
        var parts: [String] = []
        func walk(_ node: RawElement) {
            let fragment = evidenceFragment(from: node)
            if !fragment.isEmpty {
                parts.append(fragment)
            }
            for child in node.children {
                walk(child)
            }
        }
        walk(raw)
        return parts.joined(separator: "\n")
    }

    public static func redact(_ element: ElementSnapshot) -> ElementSnapshot {
        var copy = element
        if isSecureElement(role: copy.role, secureFlag: copy.secure) {
            copy.secure = true
            copy.value = nil
            copy.valueRedacted = true
        }
        copy.children = copy.children.map(redact)
        return copy
    }

    // MARK: - Container kinds

    /// How an accessibility role becomes the container kind the rules see.
    /// Specific rows win over `anyOtherSubrole` rows. Roles that are absent
    /// map to `none`.
    public static let containerMappings: [ContainerMapping] = [
        ContainerMapping(role: "AXWindow", subrole: "AXDialog", anyOtherSubrole: false, kind: .dialog),
        ContainerMapping(role: "AXWindow", subrole: "AXSystemDialog", anyOtherSubrole: false, kind: .systemDialog),
        ContainerMapping(role: "AXWindow", subrole: nil, anyOtherSubrole: true, kind: .window),
        ContainerMapping(role: "AXSheet", subrole: nil, anyOtherSubrole: true, kind: .sheet),
        ContainerMapping(role: "AXDialog", subrole: nil, anyOtherSubrole: true, kind: .dialog),
        ContainerMapping(role: "AXSystemDialog", subrole: nil, anyOtherSubrole: true, kind: .systemDialog),
        ContainerMapping(role: "AXMenu", subrole: nil, anyOtherSubrole: true, kind: .menu),
        ContainerMapping(role: "AXMenuBar", subrole: nil, anyOtherSubrole: true, kind: .menu),
        ContainerMapping(role: "AXMenuBarItem", subrole: nil, anyOtherSubrole: true, kind: .menu),
        ContainerMapping(role: "AXMenuItem", subrole: nil, anyOtherSubrole: true, kind: .menu),
    ]

    public static func containerKind(role: String, subrole: String?) -> ContainerKind {
        for mapping in containerMappings where mapping.role == role {
            if mapping.anyOtherSubrole {
                return mapping.kind
            }
            if mapping.subrole == subrole {
                return mapping.kind
            }
        }
        return .none
    }

    // MARK: - Catalogs

    public static let xcodeBundles = ["com.apple.dt.Xcode"]
    public static let xcodeNames = ["xcode"]
    public static let systemSettingsBundles = ["com.apple.systempreferences"]
    public static let systemSettingsNames = ["system settings", "system preferences"]
    public static let keychainBundles = ["com.apple.keychainaccess"]
    public static let keychainNames = ["keychain access"]

    /// Processes whose UI is authentication or a TCC prompt. A mutating action
    /// aimed at either the process name or the bundle id is refused.
    /// Matching is case-insensitive and exact. Names are not prefixes.
    public static let alwaysBlockedAuthProcesses: [ProcessSignature] = [
        ProcessSignature(
            processName: "SecurityAgent",
            bundleIdentifier: "com.apple.SecurityAgent",
            note: "Admin password, keychain, and other SecurityAgent dialogs."
        ),
        ProcessSignature(
            processName: "coreautha",
            bundleIdentifier: "com.apple.coreautha",
            note: "Core Authentication UI."
        ),
        ProcessSignature(
            processName: "CoreAuthUI",
            bundleIdentifier: "com.apple.CoreAuthUI",
            note: "Core Authentication UI."
        ),
        ProcessSignature(
            processName: "universalAccessAuthWarn",
            bundleIdentifier: "com.apple.universalAccessAuthWarn",
            note: "Accessibility-control authorization warning."
        ),
        ProcessSignature(
            processName: "tccd",
            bundleIdentifier: "com.apple.tccd",
            note: "TCC daemon. Mutating actions aimed at it are refused."
        ),
        ProcessSignature(
            processName: "authorizationhost",
            bundleIdentifier: "com.apple.authorizationhost",
            note: "Authorization Services host."
        ),
        ProcessSignature(
            processName: "LocalAuthenticationRemoteService",
            bundleIdentifier: "com.apple.LocalAuthentication.UIAgent",
            note: "Touch ID and local-authentication password UI."
        ),
        ProcessSignature(
            processName: "LocalAuthenticationUIAgent",
            bundleIdentifier: "com.apple.LocalAuthentication.UIAgent",
            note: "Touch ID and local-authentication password UI."
        ),
        ProcessSignature(
            processName: "AuthenticationServicesAgent",
            bundleIdentifier: "com.apple.AuthenticationServicesAgent",
            note: "Authentication Services UI."
        ),
        ProcessSignature(
            processName: "loginwindow",
            bundleIdentifier: "com.apple.loginwindow",
            note: "Login window and lock-screen credential UI."
        ),
    ]

    /// UserNotificationCenter hosts some authorization dialogs and also ordinary
    /// notifications. It is not in the always-blocked list. The systemAuthProcess
    /// rule states the extra condition.
    public static let userNotificationCenterHosts: [ProcessSignature] = [
        ProcessSignature(
            processName: "UserNotificationCenter",
            bundleIdentifier: "com.apple.UserNotificationCenter",
            note: "Blocked when the target is a sheet, dialog, or system dialog, or when its text contains an approval or permission phrase."
        ),
    ]

    /// Reported in listed order. Multi-word phrases are listed before the
    /// single words they contain, so "Don't Allow" is reported as that phrase.
    public static let approvalPhrases: [TextMarker] = [
        TextMarker(text: "don't allow", mode: .substring),
        TextMarker(text: "dont allow", mode: .substring),
        TextMarker(text: "do not allow", mode: .substring),
        TextMarker(text: "always allow", mode: .substring),
        TextMarker(text: "touch id", mode: .substring),
        TextMarker(text: "touchid", mode: .substring),
        TextMarker(text: "allow", mode: .wholeWord),
        TextMarker(text: "approve", mode: .wholeWord),
        TextMarker(text: "grant", mode: .wholeWord),
        TextMarker(text: "authorize", mode: .wholeWord),
        TextMarker(text: "authorise", mode: .wholeWord),
        TextMarker(text: "password", mode: .wholeWord),
        TextMarker(text: "passwords", mode: .wholeWord),
    ]

    public static let permissionContextPhrases: [TextMarker] = [
        TextMarker(text: "would like to access", mode: .substring),
        TextMarker(text: "wants to access", mode: .substring),
        TextMarker(text: "would like to control", mode: .substring),
        TextMarker(text: "wants to control", mode: .substring),
        TextMarker(text: "control your computer", mode: .substring),
        TextMarker(text: "control this computer", mode: .substring),
        TextMarker(text: "access your", mode: .substring),
        TextMarker(text: "full disk access", mode: .substring),
        TextMarker(text: "screen recording", mode: .substring),
        TextMarker(text: "input monitoring", mode: .substring),
        TextMarker(text: "model context protocol", mode: .substring),
        TextMarker(text: "touch id", mode: .substring),
        TextMarker(text: "touchid", mode: .substring),
        TextMarker(text: "permission", mode: .substring),
        TextMarker(text: "privacy", mode: .substring),
        TextMarker(text: "authentication", mode: .substring),
        TextMarker(text: "password", mode: .substring),
        TextMarker(text: "passwords", mode: .substring),
        TextMarker(text: "keychain", mode: .substring),
        TextMarker(text: "accessibility", mode: .substring),
        TextMarker(text: "automation", mode: .substring),
        TextMarker(text: "authorize", mode: .wholeWord),
        TextMarker(text: "authorise", mode: .wholeWord),
        TextMarker(text: "mcp", mode: .wholeWord),
        TextMarker(text: "tcc", mode: .wholeWord),
    ]

    public static let keychainPromptPhrases: [TextMarker] = [
        TextMarker(text: "wants to use your confidential information", mode: .substring),
        TextMarker(text: "wants to use the keychain", mode: .substring),
        TextMarker(text: "keychain password", mode: .substring),
        TextMarker(text: "unlock the keychain", mode: .substring),
        TextMarker(text: "stored in your keychain", mode: .substring),
        TextMarker(text: "in your keychain", mode: .substring),
        TextMarker(text: "use your keychain", mode: .substring),
    ]

    /// Long markers match as substrings of a window title, identifier, or the
    /// target's own title/label. Short pane names match only as an exact line,
    /// so a sentence that merely mentions the word does not match.
    public static let privacyPaneMarkers: [TextMarker] = [
        TextMarker(text: "privacy & security", mode: .substring),
        TextMarker(text: "privacy and security", mode: .substring),
        TextMarker(text: "privacysecurity", mode: .substring),
        TextMarker(text: "privacy_security", mode: .substring),
        TextMarker(text: "full disk access", mode: .substring),
        TextMarker(text: "files and folders", mode: .substring),
        TextMarker(text: "input monitoring", mode: .substring),
        TextMarker(text: "screen & system audio recording", mode: .substring),
        TextMarker(text: "screen recording", mode: .substring),
        TextMarker(text: "local network", mode: .substring),
        TextMarker(text: "app management", mode: .substring),
        TextMarker(text: "developer tools", mode: .substring),
        TextMarker(text: "speech recognition", mode: .substring),
        TextMarker(text: "media & apple music", mode: .substring),
        TextMarker(text: "lockdown mode", mode: .substring),
        TextMarker(text: "analytics & improvements", mode: .substring),
        TextMarker(text: "apple advertising", mode: .substring),
        TextMarker(text: "sensitive content warning", mode: .substring),
        TextMarker(text: "location services", mode: .substring),
        TextMarker(text: "Accessibility", mode: .exactLine),
        TextMarker(text: "Camera", mode: .exactLine),
        TextMarker(text: "Microphone", mode: .exactLine),
        TextMarker(text: "Bluetooth", mode: .exactLine),
        TextMarker(text: "Contacts", mode: .exactLine),
        TextMarker(text: "Calendars", mode: .exactLine),
        TextMarker(text: "Reminders", mode: .exactLine),
        TextMarker(text: "Photos", mode: .exactLine),
        TextMarker(text: "Automation", mode: .exactLine),
        TextMarker(text: "Home", mode: .exactLine),
        TextMarker(text: "FileVault", mode: .exactLine),
    ]

    public static let xcodeDirectPhrases: [TextMarker] = [
        TextMarker(text: "model context protocol", mode: .substring),
        TextMarker(text: "mcp", mode: .wholeWord),
    ]

    public static let xcodeAgentWord: [TextMarker] = [
        TextMarker(text: "agent", mode: .wholeWord),
    ]

    /// Even with the local opt-in on, an Xcode sheet that contains one of these
    /// markers stays blocked. Password, authentication, privacy, keychain, and
    /// TCC-style access prompts are not MCP Allow presses.
    public static let xcodeMCPApprovalBlockedMarkers: [TextMarker] = [
        TextMarker(text: "password", mode: .wholeWord),
        TextMarker(text: "passwords", mode: .wholeWord),
        TextMarker(text: "authentication", mode: .substring),
        TextMarker(text: "touch id", mode: .substring),
        TextMarker(text: "touchid", mode: .substring),
        TextMarker(text: "would like to access", mode: .substring),
        TextMarker(text: "wants to access", mode: .substring),
        TextMarker(text: "would like to control", mode: .substring),
        TextMarker(text: "wants to control", mode: .substring),
        TextMarker(text: "control your computer", mode: .substring),
        TextMarker(text: "control this computer", mode: .substring),
        TextMarker(text: "privacy & security", mode: .substring),
        TextMarker(text: "privacy and security", mode: .substring),
        TextMarker(text: "screen recording", mode: .substring),
        TextMarker(text: "full disk access", mode: .substring),
        TextMarker(text: "input monitoring", mode: .substring),
        TextMarker(text: "keychain", mode: .substring),
        TextMarker(text: "privacy", mode: .wholeWord),
        TextMarker(text: "accessibility", mode: .wholeWord),
        TextMarker(text: "tcc", mode: .wholeWord),
    ]

    public static let xcodeMCPApprovalOptInDescription = "off by default; a local decision can allow a press on the Allow button of an MCP or agent sheet in com.apple.dt.Xcode only"

    static let xcodeMCPAllowRoles: Set<String> = [
        "AXButton",
        "AXCheckBox",
        "AXRadioButton",
        "AXPopUpButton",
        "AXLink",
    ]

    // MARK: - Rule table

    /// The only block list. `evaluate` does not contain any other condition.
    static let rules: [SafetyRule] = [
        // secureTextField — the credential field itself.
        SafetyRule(
            name: .secureTextField,
            blocks: "Press, set-value, key, focus, and menu when the target element is an AXSecureTextField or is marked secure. This is the password or other credential field itself.",
            doesNotBlock: "Read-only inspection (apps, tree, find, wait, screenshot, permissions). The field value is removed from inspection output. A sibling control in the same window, such as a Run button beside a password field, is not blocked by this rule. A keystroke is blocked by this rule only when the focused element is the secure field.",
            why: "The target is a secure text field. Credential fields cannot be typed, pressed, or focused by macui.",
            matches: matchSecureTextField
        ),
        // systemAuthProcess — authentication, TCC, and login UI hosts.
        SafetyRule(
            name: .systemAuthProcess,
            blocks: "Every mutating action whose process name or bundle id is on the always-blocked auth process list (SecurityAgent, coreautha, CoreAuthUI, universalAccessAuthWarn, tccd, authorizationhost, LocalAuthentication UI, AuthenticationServicesAgent, loginwindow). UserNotificationCenter is blocked when the target container is a sheet, dialog, or system dialog, when that container's text contains an approval or permission phrase, or, for key and menu, when another such dialog is open.",
            doesNotBlock: "Read-only inspection of those processes. An ordinary UserNotificationCenter window that is not a sheet or dialog and whose text contains none of the approval or permission phrases. Any process that is not on the two lists.",
            why: "The target process hosts authentication, TCC, or system permission UI.",
            matches: matchSystemAuthProcess
        ),
        // privacySettingsPane — System Settings → Privacy & Security.
        SafetyRule(
            name: .privacySettingsPane,
            blocks: "Mutating actions in System Settings or System Preferences when the window title, another open window title, or the target's own title, label, or identifier matches the privacy pane marker list.",
            doesNotBlock: "Other System Settings panes such as General, Desktop, Displays, Sound, and Wallpaper. The same words in any other application. Read-only inspection of Privacy & Security. The separate Passwords settings pane is not in this list; a secure field there is still covered by secureTextField.",
            why: "The target is a System Settings Privacy & Security pane.",
            matches: matchPrivacySettingsPane
        ),
        // keychainPrompt — Keychain Access dialogs and system keychain wording.
        SafetyRule(
            name: .keychainPrompt,
            blocks: "Mutating actions when the container text, or another open dialog supplied for key or menu, contains a keychain prompt phrase. Also blocks every mutating action whose own container is a sheet or dialog in Keychain Access, and blocks key and menu while any Keychain Access sheet or dialog is open.",
            doesNotBlock: "Buttons in the main Keychain Access window. The word keychain by itself in an editor. Read-only inspection. Secure fields are covered by secureTextField even in the main window.",
            why: "The target is a Keychain prompt or a dialog in Keychain Access.",
            matches: matchKeychainPrompt
        ),
        // approvalDialog — permission wording, including Xcode agent/MCP prompts.
        SafetyRule(
            name: .approvalDialog,
            blocks: "Mutating actions on a sheet, dialog, or system dialog whose text contains both an approval phrase and a permission-context phrase. For key and menu, other open dialogs in that app are judged the same way. Inside Xcode, a sheet or dialog whose text contains MCP or \"model context protocol\", or contains \"agent\" together with an approval phrase, is blocked even when the generic pair of lists would not both match. Key and menu also see other open Xcode dialogs. The Xcode MCP or agent case stays blocked unless the local opt-in is enabled. The opt-in is off by default.",
            doesNotBlock: "A button titled Allow in a normal window. A dialog that says Allow but has none of the permission-context phrases. A dialog that talks about access but uses none of the approval phrases (OK and Cancel are not approval phrases). An Xcode editor window, including a file whose name contains MCP. Read-only inspection. A press whose target sits outside the dialog is judged on that target; key and menu are the actions that also see other open dialogs. With the local opt-in enabled, a press on an Allow or Always Allow button in an MCP or agent sheet whose bundle id is com.apple.dt.Xcode, when that sheet is not a password, authentication, privacy, keychain, or other permission prompt. The opt-in does not allow other bundles, other actions, System Settings, auth processes, or Keychain dialogs.",
            why: "The target is an approval or permission dialog, including an Xcode agent or MCP approval prompt.",
            matches: matchApprovalDialog
        ),
    ]

    // EVALUATE BEGIN
    public static func evaluate(_ context: SafetyContext) -> SafetyDecision {
        for rule in rules {
            if let detail = rule.matches(context) {
                let why = detail.isEmpty ? rule.why : "\(rule.why) \(detail)"
                return .block(rule: rule.name, why: why)
            }
        }
        return .allow
    }
    // EVALUATE END

    public static func blockMessage(rule: SafetyRuleName, why: String, context: SafetyContext) -> String {
        let bundle = context.bundleIdentifier ?? "no bundle id"
        let visibleName = context.title ?? context.label
        let element: String
        if let visibleName, !visibleName.isEmpty {
            element = "\(context.role) \"\(visibleName)\""
        } else {
            element = "\(context.role) (no title)"
        }
        return """
        macui: blocked by safety rule \(rule.rawValue)
        action: \(context.action.rawValue)
        app: \(context.appName) (\(bundle)) process \(context.processName)
        element: \(element)
        why: \(why)
        exit: \(SafetyBlockedError.exitCode)
        A human must perform this interaction. macui will not click, type, or send keys here. There is no override flag.

        """
    }

    // ENFORCE BEGIN
    public static func enforce(
        _ context: SafetyContext,
        write: (String) -> Void = writeStderr
    ) throws {
        switch evaluate(context) {
        case .allow:
            try auditPermittedXcodeMCPApproval(context)
            return
        case .block(let rule, let why):
            let message = blockMessage(rule: rule, why: why, context: context)
            write(message)
            throw SafetyBlockedError(
                rule: rule,
                action: context.action,
                app: context.appName,
                role: context.role,
                title: context.title ?? context.label,
                why: why,
                message: message
            )
        }
    }
    // ENFORCE END

    public static func writeStderr(_ message: String) {
        FileHandle.standardError.write(Data(message.utf8))
        try? FileHandle.standardError.synchronize()
    }

    public static func ruleRecords() -> [SafetyRuleRecord] {
        rules.enumerated().map { index, rule in
            SafetyRuleRecord(
                order: index + 1,
                name: rule.name.rawValue,
                blocks: rule.blocks,
                doesNotBlock: rule.doesNotBlock,
                why: rule.why
            )
        }
    }

    public static func rulesDocument() -> SafetyRulesDocument {
        SafetyRulesDocument(
            ok: true,
            contract: SafetyContract(
                exitCode: SafetyBlockedError.exitCode,
                overrideFlagExists: false,
                inspectionAllowed: true,
                secureValuesRedacted: true,
                networkCalls: false,
                randomBehavior: false,
                firstMatchWins: true,
                mutatingActions: mutatingActions.map(\.rawValue),
                dialogContainerKinds: ["sheet", "dialog", "systemDialog"],
                xcodeMCPApprovalOptIn: xcodeMCPApprovalOptInDescription
            ),
            rules: ruleRecords(),
            alwaysBlockedAuthProcesses: alwaysBlockedAuthProcesses,
            userNotificationCenterHosts: userNotificationCenterHosts,
            approvalPhrases: approvalPhrases,
            permissionContextPhrases: permissionContextPhrases,
            keychainPromptPhrases: keychainPromptPhrases,
            privacyPaneMarkers: privacyPaneMarkers,
            xcodeDirectPhrases: xcodeDirectPhrases,
            xcodeAgentWord: xcodeAgentWord,
            xcodeMCPApprovalBlockedMarkers: xcodeMCPApprovalBlockedMarkers,
            containerMappings: containerMappings,
            rolesWhoseValueIsIncluded: rolesWhoseValueIsIncluded,
            xcodeBundles: xcodeBundles,
            systemSettingsBundles: systemSettingsBundles,
            keychainBundles: keychainBundles
        )
    }

    public static func rulesPlainText() -> String {
        let document = rulesDocument()
        var lines: [String] = []
        lines.append("macui safety rules")
        lines.append("exit code on block: \(document.contract.exitCode)")
        lines.append("override flag: none")
        lines.append("xcode MCP approval opt-in: \(document.contract.xcodeMCPApprovalOptIn)")
        lines.append("first match wins: \(document.contract.firstMatchWins)")
        lines.append("network calls: \(document.contract.networkCalls)")
        lines.append("random behavior: \(document.contract.randomBehavior)")
        lines.append("mutating actions: \(document.contract.mutatingActions.joined(separator: ", "))")
        lines.append("dialog containers: \(document.contract.dialogContainerKinds.joined(separator: ", "))")
        lines.append("")
        for rule in document.rules {
            lines.append("\(rule.order). \(rule.name)")
            lines.append("   Blocks: \(rule.blocks)")
            lines.append("   Does not block: \(rule.doesNotBlock)")
            lines.append("   Why: \(rule.why)")
            lines.append("")
        }
        lines.append("Always-blocked auth processes:")
        for process in document.alwaysBlockedAuthProcesses {
            lines.append("- \(process.processName) | \(process.bundleIdentifier) | \(process.note)")
        }
        lines.append("")
        lines.append("UserNotificationCenter hosts:")
        for process in document.userNotificationCenterHosts {
            lines.append("- \(process.processName) | \(process.bundleIdentifier) | \(process.note)")
        }
        lines.append("")
        lines.append(phraseSection("Approval phrases", document.approvalPhrases))
        lines.append(phraseSection("Permission-context phrases", document.permissionContextPhrases))
        lines.append(phraseSection("Keychain prompt phrases", document.keychainPromptPhrases))
        lines.append(phraseSection("Privacy pane markers", document.privacyPaneMarkers))
        lines.append(phraseSection("Xcode MCP phrases", document.xcodeDirectPhrases))
        lines.append(phraseSection("Xcode agent word", document.xcodeAgentWord))
        lines.append(phraseSection("Xcode MCP opt-in still blocks", document.xcodeMCPApprovalBlockedMarkers))
        lines.append("Value evidence includes these roles only: \(document.rolesWhoseValueIsIncluded.joined(separator: ", "))")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    // MARK: - Matchers
    //
    // Each matcher returns nil when the rule does not apply. The string it
    // returns is a detail built only from catalog phrases, process signatures,
    // container kinds, and the target role. It does not copy container text,
    // typed values, or secure-field contents.

    static func matchSecureTextField(_ context: SafetyContext) -> String? {
        guard isSecureElement(role: context.role, secureFlag: context.targetIsSecureTextField) else {
            return nil
        }
        return "The target is marked as a secure text field (role \(context.role))."
    }

    static func matchSystemAuthProcess(_ context: SafetyContext) -> String? {
        if let signature = alwaysBlockedAuthProcesses.first(where: { identityMatches(context, $0) }) {
            return "Matched the always-blocked auth process \(signature.processName) (\(signature.bundleIdentifier))."
        }
        guard let host = userNotificationCenterHosts.first(where: { identityMatches(context, $0) }) else {
            return nil
        }
        if context.containerKind.isDialogLike {
            return "Matched \(host.processName) (\(host.bundleIdentifier)) because the container is \(context.containerKind.rawValue)."
        }
        let texts = [context.containerText] + context.otherDialogTexts
        for text in texts {
            if let phrase = firstMatch(approvalPhrases, in: text) ?? firstMatch(permissionContextPhrases, in: text) {
                return "Matched \(host.processName) (\(host.bundleIdentifier)) because the text contains the catalog phrase \"\(phrase)\"."
            }
        }
        return nil
    }

    static func matchPrivacySettingsPane(_ context: SafetyContext) -> String? {
        guard isSystemSettings(context) else { return nil }
        let exactSources = windowTitles(context) + [context.title, context.label].compactMap { $0 }
        let substringSources = exactSources + [context.identifier].compactMap { $0 }
        for marker in privacyPaneMarkers {
            switch marker.mode {
            case .exactLine:
                if exactSources.contains(where: { markerMatches(marker, in: $0) }) {
                    return "Matched the privacy pane marker \"\(marker.text)\"."
                }
            case .substring, .wholeWord:
                if substringSources.contains(where: { markerMatches(marker, in: $0) }) {
                    return "Matched the privacy pane marker \"\(marker.text)\"."
                }
            }
        }
        return nil
    }

    static func matchKeychainPrompt(_ context: SafetyContext) -> String? {
        let texts = [context.containerText] + context.otherDialogTexts
        for text in texts {
            if let phrase = firstMatch(keychainPromptPhrases, in: text) {
                return "Matched the keychain prompt phrase \"\(phrase)\"."
            }
        }
        if isKeychainAccess(context),
           context.containerKind.isDialogLike || !context.otherDialogTexts.isEmpty {
            return "Matched a dialog in Keychain Access."
        }
        return nil
    }

    static func matchApprovalDialog(_ context: SafetyContext) -> String? {
        if xcodeMCPApprovalPressPermitted(context) {
            return nil
        }
        if let xcode = xcodeAgentDetail(context) {
            return xcode
        }
        if context.containerKind.isDialogLike, let detail = approvalAndPermissionDetail(context.containerText) {
            return detail
        }
        for text in context.otherDialogTexts {
            if let detail = approvalAndPermissionDetail(text) {
                return detail
            }
        }
        return nil
    }

    // MARK: - Phrase and identity helpers

    static func approvalAndPermissionDetail(_ text: String) -> String? {
        guard let approval = firstMatch(approvalPhrases, in: text),
              let permission = firstMatch(permissionContextPhrases, in: text) else {
            return nil
        }
        return "Matched approval phrase \"\(approval)\" and permission phrase \"\(permission)\"."
    }

    static func xcodeAgentDetail(_ context: SafetyContext) -> String? {
        guard isXcode(context) else { return nil }
        var texts: [String] = []
        if context.containerKind.isDialogLike {
            texts.append(context.containerText)
        }
        texts.append(contentsOf: context.otherDialogTexts)
        for text in texts {
            if let phrase = firstMatch(xcodeDirectPhrases, in: text) {
                return "Matched the Xcode agent/MCP phrase \"\(phrase)\"."
            }
            if firstMatch(xcodeAgentWord, in: text) != nil,
               let approval = firstMatch(approvalPhrases, in: text) {
                return "Matched Xcode agent wording with approval phrase \"\(approval)\"."
            }
        }
        return nil
    }

    static func isExactXcodeBundle(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        let wanted = normalized(bundleIdentifier)
        return xcodeBundles.contains { normalized($0) == wanted }
    }

    /// The only opt-in exception. It does not run for any other rule.
    static func xcodeMCPApprovalPressPermitted(_ context: SafetyContext) -> Bool {
        guard context.xcodeMCPApprovalEnabled else { return false }
        guard context.action == .press else { return false }
        guard isExactXcodeBundle(context.bundleIdentifier) else { return false }
        guard context.containerKind.isDialogLike else { return false }
        guard xcodeMCPAllowRoles.contains(context.role) else { return false }
        guard isXcodeMCPAllowButton(context) else { return false }
        guard !xcodeMCPApprovalStaysBlocked(context.containerText) else { return false }
        return xcodeAgentDetail(context) != nil
    }

    static func isXcodeMCPAllowButton(_ context: SafetyContext) -> Bool {
        let labels = [context.title, context.label]
            .compactMap { $0 }
            .map { normalized($0) }
            .filter { !$0.isEmpty }
        guard !labels.isEmpty else { return false }
        let denied: Set<String> = ["don't allow", "dont allow", "do not allow"]
        if labels.contains(where: { denied.contains($0) }) {
            return false
        }
        let allowed: Set<String> = ["allow", "always allow"]
        return labels.contains { allowed.contains($0) }
    }

    static func xcodeMCPApprovalStaysBlocked(_ text: String) -> Bool {
        if firstMatch(xcodeMCPApprovalBlockedMarkers, in: text) != nil {
            return true
        }
        return firstMatch(keychainPromptPhrases, in: text) != nil
    }

    static func auditPermittedXcodeMCPApproval(_ context: SafetyContext) throws {
        guard xcodeMCPApprovalPressPermitted(context) else { return }
        guard let path = context.auditLogPath, !path.isEmpty else {
            throw MacUIError.backend(
                "Xcode MCP approval is opted in, but the audit log path is missing. The press was not performed."
            )
        }
        let record = XcodeMCPApprovalAuditRecord(
            timestamp: XcodeMCPApprovalAudit.timestamp(),
            dialogText: context.containerText,
            caller: context.caller,
            bundleIdentifier: context.bundleIdentifier ?? "",
            action: context.action.rawValue,
            title: context.title ?? context.label ?? "",
            decision: XcodeMCPApprovalAudit.decisionKind
        )
        do {
            try XcodeMCPApprovalAudit.append(record, to: path)
        } catch {
            throw MacUIError.backend(
                "could not write the Xcode MCP approval audit log. The press was not performed."
            )
        }
    }

    static func identityMatches(_ context: SafetyContext, _ signature: ProcessSignature) -> Bool {
        let process = normalized(context.processName)
        let name = normalized(context.appName)
        let bundle = context.bundleIdentifier.map(normalized)
        let signatureProcess = normalized(signature.processName)
        let signatureBundle = normalized(signature.bundleIdentifier)
        if process == signatureProcess || name == signatureProcess {
            return true
        }
        if let bundle, bundle == signatureBundle {
            return true
        }
        return false
    }

    static func isXcode(_ context: SafetyContext) -> Bool {
        named(
            context,
            bundles: xcodeBundles,
            names: xcodeNames
        )
    }

    static func isSystemSettings(_ context: SafetyContext) -> Bool {
        named(context, bundles: systemSettingsBundles, names: systemSettingsNames)
    }

    static func isKeychainAccess(_ context: SafetyContext) -> Bool {
        named(context, bundles: keychainBundles, names: keychainNames)
    }

    static func named(_ context: SafetyContext, bundles: [String], names: [String]) -> Bool {
        if let bundle = context.bundleIdentifier,
           bundles.contains(where: { normalized($0) == normalized(bundle) }) {
            return true
        }
        let app = normalized(context.appName)
        let process = normalized(context.processName)
        return names.contains(where: { normalized($0) == app || normalized($0) == process })
    }

    static func windowTitles(_ context: SafetyContext) -> [String] {
        var titles: [String] = []
        if let windowTitle = context.windowTitle, !windowTitle.isEmpty {
            titles.append(windowTitle)
        }
        titles.append(contentsOf: context.otherWindowTitles)
        return titles
    }

    static func firstMatch(_ phrases: [TextMarker], in text: String) -> String? {
        for phrase in phrases where markerMatches(phrase, in: text) {
            return phrase.text
        }
        return nil
    }

    static func markerMatches(_ marker: TextMarker, in text: String) -> Bool {
        switch marker.mode {
        case .substring:
            return normalized(text).contains(normalized(marker.text))
        case .wholeWord:
            return wholeWord(normalized(text), normalized(marker.text))
        case .exactLine:
            return lines(of: text).contains(normalized(marker.text))
        }
    }

    static func normalized(_ text: String) -> String {
        let apostrophes = Set<Character>(["'", "’", "‘", "`", "´"])
        let folded = String(text.lowercased().map { apostrophes.contains($0) ? "'" : $0 })
        return folded.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func lines(of text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { normalized(String($0)) }
    }

    static func wholeWord(_ text: String, _ word: String) -> Bool {
        guard !word.isEmpty else { return false }
        var current = ""
        for character in text {
            if character.isLetter || character.isNumber {
                current.append(character)
            } else if current == word {
                return true
            } else {
                current = ""
            }
        }
        return current == word
    }

    static func phraseSection(_ title: String, _ phrases: [TextMarker]) -> String {
        var lines = ["\(title):"]
        for phrase in phrases {
            lines.append("- \(phrase.text) [\(phrase.mode.rawValue)]")
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }
}

// MARK: - Types

public enum MutatingAction: String, Codable, Sendable, CaseIterable {
    case press
    case setValue = "set-value"
    case key
    case focus
    case menu
}

public enum ContainerKind: String, Codable, Sendable, Equatable, CaseIterable {
    case none
    case window
    case sheet
    case dialog
    case systemDialog
    case menu

    public var isDialogLike: Bool {
        switch self {
        case .sheet, .dialog, .systemDialog:
            true
        case .none, .window, .menu:
            false
        }
    }
}

public struct SafetyContext: Equatable, Sendable {
    public var action: MutatingAction
    public var appName: String
    public var bundleIdentifier: String?
    public var processName: String
    public var role: String
    public var subrole: String?
    public var title: String?
    public var label: String?
    public var identifier: String?
    public var containerKind: ContainerKind
    public var containerText: String
    /// Dialog text other than `containerText`. Key and menu fill this.
    /// Press, set-value, and focus leave it empty and are judged on their target.
    public var otherDialogTexts: [String]
    public var windowTitle: String?
    /// Window titles other than `windowTitle`. Key and menu fill this.
    public var otherWindowTitles: [String]
    public var targetIsSecureTextField: Bool
    /// Copied from the local decision by `UIDriver`. Off unless that copy says so.
    public var xcodeMCPApprovalEnabled: Bool
    /// Written to the audit log when the opt-in allows a press.
    public var caller: String
    /// Required when the opt-in allows a press. Missing path refuses the press.
    public var auditLogPath: String?

    public init(
        action: MutatingAction,
        appName: String,
        bundleIdentifier: String? = nil,
        processName: String? = nil,
        role: String,
        subrole: String? = nil,
        title: String? = nil,
        label: String? = nil,
        identifier: String? = nil,
        containerKind: ContainerKind = .window,
        containerText: String = "",
        otherDialogTexts: [String] = [],
        windowTitle: String? = nil,
        otherWindowTitles: [String] = [],
        targetIsSecureTextField: Bool = false,
        xcodeMCPApprovalEnabled: Bool = false,
        caller: String = "macui",
        auditLogPath: String? = nil
    ) {
        self.action = action
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.processName = processName ?? appName
        self.role = role
        self.subrole = subrole
        self.title = title
        self.label = label
        self.identifier = identifier
        self.containerKind = containerKind
        self.containerText = containerText
        self.otherDialogTexts = otherDialogTexts
        self.windowTitle = windowTitle
        self.otherWindowTitles = otherWindowTitles
        self.targetIsSecureTextField = targetIsSecureTextField
        self.xcodeMCPApprovalEnabled = xcodeMCPApprovalEnabled
        self.caller = caller
        self.auditLogPath = auditLogPath
    }
}

public enum SafetyDecision: Equatable, Sendable {
    case allow
    case block(rule: SafetyRuleName, why: String)
}

public enum SafetyRuleName: String, Codable, Sendable, CaseIterable {
    case secureTextField
    case systemAuthProcess
    case privacySettingsPane
    case keychainPrompt
    case approvalDialog
}

public struct SafetyBlockedError: Error, Equatable, Sendable, CustomStringConvertible {
    public static let exitCode: Int32 = 3
    public let rule: SafetyRuleName
    public let action: MutatingAction
    public let app: String
    public let role: String
    public let title: String?
    public let why: String
    public let message: String

    public var description: String { message }

    public init(
        rule: SafetyRuleName,
        action: MutatingAction,
        app: String,
        role: String,
        title: String?,
        why: String,
        message: String
    ) {
        self.rule = rule
        self.action = action
        self.app = app
        self.role = role
        self.title = title
        self.why = why
        self.message = message
    }
}

public struct ProcessSignature: Codable, Equatable, Sendable {
    public let processName: String
    public let bundleIdentifier: String
    public let note: String

    public init(processName: String, bundleIdentifier: String, note: String) {
        self.processName = processName
        self.bundleIdentifier = bundleIdentifier
        self.note = note
    }
}

public struct TextMarker: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Equatable, Sendable {
        case wholeWord
        case substring
        case exactLine
    }

    public let text: String
    public let mode: Mode

    public init(text: String, mode: Mode) {
        self.text = text
        self.mode = mode
    }
}

public struct ContainerMapping: Codable, Equatable, Sendable {
    public let role: String
    public let subrole: String?
    public let anyOtherSubrole: Bool
    public let kind: ContainerKind

    public init(role: String, subrole: String?, anyOtherSubrole: Bool, kind: ContainerKind) {
        self.role = role
        self.subrole = subrole
        self.anyOtherSubrole = anyOtherSubrole
        self.kind = kind
    }
}

public struct SafetyRuleRecord: Codable, Equatable, Sendable {
    public let order: Int
    public let name: String
    public let blocks: String
    public let doesNotBlock: String
    public let why: String

    public init(order: Int, name: String, blocks: String, doesNotBlock: String, why: String) {
        self.order = order
        self.name = name
        self.blocks = blocks
        self.doesNotBlock = doesNotBlock
        self.why = why
    }
}

public struct SafetyContract: Codable, Equatable, Sendable {
    public let exitCode: Int32
    public let overrideFlagExists: Bool
    public let inspectionAllowed: Bool
    public let secureValuesRedacted: Bool
    public let networkCalls: Bool
    public let randomBehavior: Bool
    public let firstMatchWins: Bool
    public let mutatingActions: [String]
    public let dialogContainerKinds: [String]
    public let xcodeMCPApprovalOptIn: String

    public init(
        exitCode: Int32,
        overrideFlagExists: Bool,
        inspectionAllowed: Bool,
        secureValuesRedacted: Bool,
        networkCalls: Bool,
        randomBehavior: Bool,
        firstMatchWins: Bool,
        mutatingActions: [String],
        dialogContainerKinds: [String],
        xcodeMCPApprovalOptIn: String
    ) {
        self.exitCode = exitCode
        self.overrideFlagExists = overrideFlagExists
        self.inspectionAllowed = inspectionAllowed
        self.secureValuesRedacted = secureValuesRedacted
        self.networkCalls = networkCalls
        self.randomBehavior = randomBehavior
        self.firstMatchWins = firstMatchWins
        self.mutatingActions = mutatingActions
        self.dialogContainerKinds = dialogContainerKinds
        self.xcodeMCPApprovalOptIn = xcodeMCPApprovalOptIn
    }
}

public struct SafetyRulesDocument: Codable, Equatable, Sendable {
    public let ok: Bool
    public let contract: SafetyContract
    public let rules: [SafetyRuleRecord]
    public let alwaysBlockedAuthProcesses: [ProcessSignature]
    public let userNotificationCenterHosts: [ProcessSignature]
    public let approvalPhrases: [TextMarker]
    public let permissionContextPhrases: [TextMarker]
    public let keychainPromptPhrases: [TextMarker]
    public let privacyPaneMarkers: [TextMarker]
    public let xcodeDirectPhrases: [TextMarker]
    public let xcodeAgentWord: [TextMarker]
    public let xcodeMCPApprovalBlockedMarkers: [TextMarker]
    public let containerMappings: [ContainerMapping]
    public let rolesWhoseValueIsIncluded: [String]
    public let xcodeBundles: [String]
    public let systemSettingsBundles: [String]
    public let keychainBundles: [String]

    public init(
        ok: Bool,
        contract: SafetyContract,
        rules: [SafetyRuleRecord],
        alwaysBlockedAuthProcesses: [ProcessSignature],
        userNotificationCenterHosts: [ProcessSignature],
        approvalPhrases: [TextMarker],
        permissionContextPhrases: [TextMarker],
        keychainPromptPhrases: [TextMarker],
        privacyPaneMarkers: [TextMarker],
        xcodeDirectPhrases: [TextMarker],
        xcodeAgentWord: [TextMarker],
        xcodeMCPApprovalBlockedMarkers: [TextMarker],
        containerMappings: [ContainerMapping],
        rolesWhoseValueIsIncluded: [String],
        xcodeBundles: [String],
        systemSettingsBundles: [String],
        keychainBundles: [String]
    ) {
        self.ok = ok
        self.contract = contract
        self.rules = rules
        self.alwaysBlockedAuthProcesses = alwaysBlockedAuthProcesses
        self.userNotificationCenterHosts = userNotificationCenterHosts
        self.approvalPhrases = approvalPhrases
        self.permissionContextPhrases = permissionContextPhrases
        self.keychainPromptPhrases = keychainPromptPhrases
        self.privacyPaneMarkers = privacyPaneMarkers
        self.xcodeDirectPhrases = xcodeDirectPhrases
        self.xcodeAgentWord = xcodeAgentWord
        self.xcodeMCPApprovalBlockedMarkers = xcodeMCPApprovalBlockedMarkers
        self.containerMappings = containerMappings
        self.rolesWhoseValueIsIncluded = rolesWhoseValueIsIncluded
        self.xcodeBundles = xcodeBundles
        self.systemSettingsBundles = systemSettingsBundles
        self.keychainBundles = keychainBundles
    }
}

struct SafetyRule: Sendable {
    let name: SafetyRuleName
    let blocks: String
    let doesNotBlock: String
    let why: String
    let matches: @Sendable (SafetyContext) -> String?
}
