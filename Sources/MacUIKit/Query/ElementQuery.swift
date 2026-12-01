import Foundation

public struct ElementPath: Equatable, Sendable {
    public struct Segment: Equatable, Sendable {
        public var role: String
        public var index: Int

        public init(role: String, index: Int) {
            self.role = role
            self.index = index
        }
    }

    public var segments: [Segment]

    public init(segments: [Segment]) {
        self.segments = segments
    }

    /// Role and sibling index only. Titles accepted by `parse` are not part of identity.
    public var canonical: String {
        segments.map { "\($0.role)[\($0.index)]" }.joined(separator: "/")
    }

    public func hasSuffix(_ other: ElementPath) -> Bool {
        guard other.segments.count <= segments.count else { return false }
        return Array(segments.suffix(other.segments.count)) == other.segments
    }

    public static func parse(_ raw: String) throws -> ElementPath {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            throw MacUIError.invalidPath("empty path")
        }
        var segments: [Segment] = []
        var index = text.startIndex

        func peek() -> Character? {
            index < text.endIndex ? text[index] : nil
        }
        func advance() {
            index = text.index(after: index)
        }

        while index < text.endIndex {
            if text[index] == "/" || text[index].isWhitespace {
                advance()
                continue
            }
            let roleStart = index
            while index < text.endIndex, text[index].isLetter || text[index].isNumber {
                advance()
            }
            let role = String(text[roleStart..<index])
            guard role.hasPrefix("AX"), role.count > 2 else {
                throw MacUIError.invalidPath("expected an AX role, found \"\(role)\"")
            }
            guard peek() == "[" else {
                throw MacUIError.invalidPath("expected [ after \(role)")
            }
            advance()
            let numberStart = index
            while index < text.endIndex, text[index].isNumber {
                advance()
            }
            guard numberStart != index, let ordinal = Int(text[numberStart..<index]) else {
                throw MacUIError.invalidPath("expected an index for \(role)")
            }
            while index < text.endIndex, text[index].isWhitespace {
                advance()
            }
            if peek() == "\"" {
                advance()
                var escaping = false
                var closed = false
                while index < text.endIndex {
                    let character = text[index]
                    advance()
                    if escaping {
                        escaping = false
                        continue
                    }
                    if character == "\\" {
                        escaping = true
                        continue
                    }
                    if character == "\"" {
                        closed = true
                        break
                    }
                }
                if !closed {
                    throw MacUIError.invalidPath("unterminated title in \(role)")
                }
            }
            guard peek() == "]" else {
                throw MacUIError.invalidPath("expected ] after \(role)[\(ordinal)]")
            }
            advance()
            segments.append(Segment(role: role, index: ordinal))
            while index < text.endIndex, text[index].isWhitespace {
                advance()
            }
            if index < text.endIndex && text[index] != "/" {
                throw MacUIError.invalidPath("unexpected text after \(role)[\(ordinal)]")
            }
        }
        guard !segments.isEmpty else {
            throw MacUIError.invalidPath("empty path")
        }
        return ElementPath(segments: segments)
    }
}

public struct ElementQuery: Equatable, Sendable {
    public var role: String?
    public var title: String?
    public var identifier: String?
    public var label: String?
    public var contains: String?

    public init(
        role: String? = nil,
        title: String? = nil,
        identifier: String? = nil,
        label: String? = nil,
        contains: String? = nil
    ) {
        self.role = role
        self.title = title
        self.identifier = identifier
        self.label = label
        self.contains = contains
    }

    public var isEmpty: Bool {
        role == nil && title == nil && identifier == nil && label == nil && contains == nil
    }

    public var description: String {
        var parts: [String] = []
        func add(_ key: String, _ value: String?) {
            guard let value else { return }
            if value.contains(where: \.isWhitespace) {
                parts.append("\(key)=\"\(value)\"")
            } else {
                parts.append("\(key)=\(value)")
            }
        }
        add("role", role)
        add("title", title)
        add("identifier", identifier)
        add("label", label)
        add("contains", contains)
        return parts.joined(separator: " ")
    }

    public static func parse(_ raw: String) throws -> ElementQuery {
        let tokens = try tokenize(raw)
        if tokens.isEmpty {
            throw MacUIError.invalidQuery("query is empty")
        }
        var query = ElementQuery()
        var seen = Set<String>()
        for token in tokens {
            guard let separator = token.firstIndex(of: "=") else {
                throw MacUIError.invalidQuery("expected key=value, found \"\(token)\"")
            }
            let key = String(token[..<separator])
            let value = String(token[token.index(after: separator)...])
            if value.isEmpty {
                throw MacUIError.invalidQuery("missing value for \(key)")
            }
            if !seen.insert(key).inserted {
                throw MacUIError.invalidQuery("duplicate query field \(key)")
            }
            switch key {
            case "role":
                query.role = value
            case "title":
                query.title = value
            case "identifier":
                query.identifier = value
            case "label":
                query.label = value
            case "contains":
                query.contains = value
            default:
                throw MacUIError.invalidQuery("unknown query field \"\(key)\"")
            }
        }
        if query.isEmpty {
            throw MacUIError.invalidQuery("query has no fields")
        }
        return query
    }

    static func tokenize(_ raw: String) throws -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        var escaping = false
        for character in raw {
            if escaping {
                current.append(character)
                escaping = false
                continue
            }
            if character == "\\" && inQuotes {
                escaping = true
                continue
            }
            if character == "\"" {
                inQuotes.toggle()
                continue
            }
            if character.isWhitespace && !inQuotes {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
                continue
            }
            current.append(character)
        }
        if inQuotes || escaping {
            throw MacUIError.invalidQuery("unterminated quote")
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }
}

public enum ElementSelector: Equatable, Sendable, CustomStringConvertible {
    case path(ElementPath)
    case query(ElementQuery)

    public var description: String {
        switch self {
        case .path(let path):
            path.canonical
        case .query(let query):
            query.description
        }
    }

    public static func parse(_ raw: String) throws -> ElementSelector {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            throw MacUIError.invalidQuery("selector is empty")
        }
        if text.contains("=") {
            let query = try ElementQuery.parse(text)
            return .query(query)
        }
        return .path(try ElementPath.parse(text))
    }
}

public enum QueryMatcher {
    public static func matches(in root: ElementSnapshot, selector: ElementSelector) -> [ElementSnapshot] {
        var found: [ElementSnapshot] = []
        func walk(_ node: ElementSnapshot) {
            if match(node, selector: selector) {
                found.append(node)
            }
            for child in node.children {
                walk(child)
            }
        }
        walk(root)
        return found
    }

    public static func firstFocused(in root: ElementSnapshot) -> ElementSnapshot? {
        if root.focused {
            return root
        }
        for child in root.children {
            if let found = firstFocused(in: child) {
                return found
            }
        }
        return nil
    }

    public static func match(_ element: ElementSnapshot, selector: ElementSelector) -> Bool {
        switch selector {
        case .path(let path):
            guard let elementPath = try? ElementPath.parse(element.path) else {
                return false
            }
            return elementPath.hasSuffix(path)
        case .query(let query):
            return match(element, query: query)
        }
    }

    public static func match(_ element: ElementSnapshot, query: ElementQuery) -> Bool {
        if let role = query.role, element.role != role {
            return false
        }
        if let title = query.title, element.title != title {
            return false
        }
        if let identifier = query.identifier, element.identifier != identifier {
            return false
        }
        if let label = query.label, element.label != label {
            return false
        }
        if let contains = query.contains {
            let haystack = [
                element.role,
                element.title,
                element.label,
                element.value,
                element.identifier,
                element.help,
            ]
            .compactMap { $0 }
            .joined(separator: "\n")
            .lowercased()
            if !haystack.contains(contains.lowercased()) {
                return false
            }
        }
        return true
    }
}
