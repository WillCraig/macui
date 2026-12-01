import Foundation

public struct KeyCombo: Equatable, Sendable {
    public enum Modifier: String, Equatable, Sendable, CaseIterable {
        case control
        case option
        case shift
        case command
        case function
    }

    public enum NamedKey: String, Equatable, Sendable, CaseIterable {
        case `return`
        case enter
        case tab
        case escape
        case space
        case left
        case right
        case up
        case down
        case delete
        case forwardDelete
        case home
        case end
        case pageUp
        case pageDown
        case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12
    }

    public enum Key: Equatable, Sendable {
        case character(Character)
        case named(NamedKey)

        public var canonical: String {
            switch self {
            case .character(let character):
                String(character)
            case .named(let named):
                named.rawValue
            }
        }
    }

    public var modifiers: [Modifier]
    public var key: Key

    public init(modifiers: [Modifier], key: Key) {
        self.modifiers = modifiers
        self.key = key
    }

    public var canonical: String {
        (modifiers.map(\.rawValue) + [key.canonical]).joined(separator: "+")
    }

    public static func parse(_ raw: String) throws -> KeyCombo {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            throw MacUIError.invalidKey("empty combo")
        }
        let parts = text.split(separator: "+", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        if parts.contains(where: \.isEmpty) {
            throw MacUIError.invalidKey(text)
        }
        let keyToken = parts[parts.count - 1]
        let modifierTokens = parts.dropLast()
        var modifiers: [Modifier] = []
        for token in modifierTokens {
            guard let modifier = modifierAlias(token) else {
                throw MacUIError.invalidKey("unknown modifier \"\(token)\" in \(text)")
            }
            if modifiers.contains(modifier) {
                throw MacUIError.invalidKey("duplicate modifier \"\(token)\"")
            }
            modifiers.append(modifier)
        }
        let key = try parseKey(keyToken, original: text)
        let order = Modifier.allCases
        modifiers.sort { lhs, rhs in
            (order.firstIndex(of: lhs) ?? 0) < (order.firstIndex(of: rhs) ?? 0)
        }
        return KeyCombo(modifiers: modifiers, key: key)
    }

    private static func modifierAlias(_ token: String) -> Modifier? {
        switch token {
        case "cmd", "command", "meta":
            .command
        case "shift":
            .shift
        case "opt", "option", "alt":
            .option
        case "ctrl", "control":
            .control
        case "fn", "function":
            .function
        default:
            nil
        }
    }

    private static func parseKey(_ token: String, original: String) throws -> Key {
        let aliases: [String: NamedKey] = [
            "return": .return,
            "enter": .enter,
            "tab": .tab,
            "escape": .escape,
            "esc": .escape,
            "space": .space,
            "spacebar": .space,
            "left": .left,
            "right": .right,
            "up": .up,
            "down": .down,
            "delete": .delete,
            "backspace": .delete,
            "forwarddelete": .forwardDelete,
            "del": .forwardDelete,
            "home": .home,
            "end": .end,
            "pageup": .pageUp,
            "pagedown": .pageDown,
            "pgup": .pageUp,
            "pgdn": .pageDown,
            "f1": .f1, "f2": .f2, "f3": .f3, "f4": .f4,
            "f5": .f5, "f6": .f6, "f7": .f7, "f8": .f8,
            "f9": .f9, "f10": .f10, "f11": .f11, "f12": .f12,
        ]
        if let named = aliases[token] {
            return .named(named)
        }
        if token.count == 1, let character = token.first, character.isLetter || character.isNumber {
            return .character(character)
        }
        throw MacUIError.invalidKey("unsupported key \"\(token)\" in \(original)")
    }
}

public enum MenuPath {
    public static func parse(_ raw: String) throws -> [String] {
        let parts = raw.split(separator: ">", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if parts.isEmpty || parts.contains(where: \.isEmpty) {
            throw MacUIError.invalidMenu(raw)
        }
        return parts
    }

    public static func normalizeTitle(_ title: String) -> String {
        title
            .replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "...", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
}
