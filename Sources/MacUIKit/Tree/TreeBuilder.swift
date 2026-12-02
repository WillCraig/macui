import Foundation

/// Assigns stable paths and the container facts `SafetyGuard` reads.
/// This file does not allow or refuse actions.
public enum TreeBuilder {
    public static func build(
        raw: RawElement,
        app: AppInfo,
        maxDepth: Int,
        maxNodes: Int = MacUIDefaults.maxNodes
    ) -> ElementSnapshot {
        var remaining = maxNodes
        let rootSegment = ElementPath.Segment(role: raw.role, index: 0)
        return buildNode(
            raw: raw,
            app: app,
            segments: [rootSegment],
            depthRemaining: maxDepth,
            nodesRemaining: &remaining,
            inherited: nil,
            windowTitle: nil
        )
    }

    public static func update(
        raw: inout RawElement,
        path: ElementPath,
        _ body: (inout RawElement) -> Void
    ) -> Bool {
        guard let first = path.segments.first, first.role == raw.role, first.index == 0 else {
            return false
        }
        return updateNode(&raw, segments: Array(path.segments.dropFirst()), body)
    }

    private static func updateNode(
        _ raw: inout RawElement,
        segments: [ElementPath.Segment],
        _ body: (inout RawElement) -> Void
    ) -> Bool {
        guard let next = segments.first else {
            body(&raw)
            return true
        }
        var seen = 0
        for index in raw.children.indices {
            if raw.children[index].role == next.role {
                if seen == next.index {
                    return updateNode(&raw.children[index], segments: Array(segments.dropFirst()), body)
                }
                seen += 1
            }
        }
        return false
    }

    public static func findIdentifier(_ identifier: String, in raw: RawElement) -> RawElement? {
        if raw.identifier == identifier {
            return raw
        }
        for child in raw.children {
            if let found = findIdentifier(identifier, in: child) {
                return found
            }
        }
        return nil
    }

    /// Removes the first descendant with this identifier. The root itself is kept.
    public static func remove(identifier: String, in raw: inout RawElement) -> Bool {
        if let index = raw.children.firstIndex(where: { $0.identifier == identifier }) {
            raw.children.remove(at: index)
            return true
        }
        for index in raw.children.indices {
            if remove(identifier: identifier, in: &raw.children[index]) {
                return true
            }
        }
        return false
    }

    public static func setValue(identifier: String, value: String, in raw: inout RawElement) -> Bool {
        if raw.identifier == identifier {
            raw.value = value
            return true
        }
        for index in raw.children.indices {
            if setValue(identifier: identifier, value: value, in: &raw.children[index]) {
                return true
            }
        }
        return false
    }

    public static func clearFocus(_ raw: inout RawElement) {
        raw.focused = false
        for index in raw.children.indices {
            clearFocus(&raw.children[index])
        }
    }

    private struct Inherited {
        var kind: ContainerKind
        var text: String
    }

    private static func buildNode(
        raw: RawElement,
        app: AppInfo,
        segments: [ElementPath.Segment],
        depthRemaining: Int,
        nodesRemaining: inout Int,
        inherited: Inherited?,
        windowTitle: String?
    ) -> ElementSnapshot {
        nodesRemaining -= 1
        let ownKind = SafetyGuard.containerKind(role: raw.role, subrole: raw.subrole)
        let secure = SafetyGuard.isSecureElement(role: raw.role, secureFlag: raw.secure)
        let ownFragment = SafetyGuard.evidenceFragment(from: raw)
        let path = ElementPath(segments: segments).canonical

        let containerKind: ContainerKind
        let containerText: String
        let effectiveWindow: String?
        let inheritedForChildren: Inherited?

        switch ownKind {
        case .sheet, .dialog, .systemDialog:
            let aggregate = SafetyGuard.aggregateEvidence(raw)
            containerKind = ownKind
            containerText = aggregate
            effectiveWindow = windowTitle
            inheritedForChildren = Inherited(kind: ownKind, text: aggregate)
        case .window:
            let title = raw.title ?? raw.label
            containerKind = .window
            containerText = ownFragment
            effectiveWindow = title ?? windowTitle
            inheritedForChildren = Inherited(kind: .window, text: ownFragment)
        case .menu:
            containerKind = .menu
            containerText = join(inherited?.text, ownFragment)
            effectiveWindow = windowTitle
            inheritedForChildren = Inherited(kind: .menu, text: ownFragment)
        case .none:
            if let inherited, inherited.kind.isDialogLike {
                containerKind = inherited.kind
                containerText = inherited.text
            } else if let inherited, inherited.kind == .window {
                containerKind = .window
                containerText = join(inherited.text, ownFragment)
            } else if let inherited {
                containerKind = inherited.kind
                containerText = join(inherited.text, ownFragment)
            } else {
                containerKind = .none
                containerText = ownFragment
            }
            effectiveWindow = windowTitle
            inheritedForChildren = inherited
        }

        var children: [ElementSnapshot] = []
        var truncated = raw.childrenTruncated
        if depthRemaining <= 0 || nodesRemaining <= 0 {
            truncated = truncated || !raw.children.isEmpty
        } else {
            var roleCounts: [String: Int] = [:]
            for child in raw.children {
                if nodesRemaining <= 0 {
                    truncated = true
                    break
                }
                let ordinal = roleCounts[child.role, default: 0]
                roleCounts[child.role] = ordinal + 1
                let childSegment = ElementPath.Segment(role: child.role, index: ordinal)
                children.append(
                    buildNode(
                        raw: child,
                        app: app,
                        segments: segments + [childSegment],
                        depthRemaining: depthRemaining - 1,
                        nodesRemaining: &nodesRemaining,
                        inherited: inheritedForChildren,
                        windowTitle: effectiveWindow
                    )
                )
            }
        }

        return ElementSnapshot(
            path: path,
            role: raw.role,
            subrole: raw.subrole,
            title: raw.title,
            label: raw.label,
            value: SafetyGuard.scrubbedValue(role: raw.role, secureFlag: raw.secure, value: raw.value),
            identifier: raw.identifier,
            help: raw.help,
            enabled: raw.enabled,
            focused: raw.focused,
            frame: raw.frame,
            secure: secure,
            valueRedacted: secure,
            containerKind: containerKind,
            containerText: containerText,
            windowTitle: effectiveWindow,
            appName: app.name,
            bundleIdentifier: app.bundleIdentifier,
            processName: app.processName,
            truncated: truncated,
            children: children
        )
    }

    private static func join(_ left: String?, _ right: String) -> String {
        let parts = [left, right].compactMap { text -> String? in
            guard let text, !text.isEmpty else { return nil }
            return text
        }
        return parts.joined(separator: "\n")
    }
}

enum TreeInspection {
    static func dialogTexts(in root: ElementSnapshot) -> [String] {
        var texts: [String] = []
        func walk(_ node: ElementSnapshot) {
            let own = SafetyGuard.containerKind(role: node.role, subrole: node.subrole)
            if own.isDialogLike {
                texts.append(node.containerText)
            }
            for child in node.children {
                walk(child)
            }
        }
        walk(root)
        return texts
    }

    static func windowTitles(in root: ElementSnapshot) -> [String] {
        var titles: [String] = []
        func walk(_ node: ElementSnapshot) {
            let own = SafetyGuard.containerKind(role: node.role, subrole: node.subrole)
            if own == .window, let title = node.title ?? node.windowTitle, !title.isEmpty {
                titles.append(title)
            }
            for child in node.children {
                walk(child)
            }
        }
        walk(root)
        return titles
    }
}

public enum OverlayGeometry {
    /// Maps an accessibility frame into image pixels.
    /// `regionOrigin` is the top-left of the captured region in the same point space as `axFrame`.
    /// Both spaces grow y downward. This math is tested; the macOS coordinate assumption is not.
    public static func imageRect(
        axFrame: ElementFrame,
        regionOriginX: Double,
        regionOriginY: Double,
        scale: Double
    ) -> ElementFrame {
        ElementFrame(
            x: (axFrame.x - regionOriginX) * scale,
            y: (axFrame.y - regionOriginY) * scale,
            width: axFrame.width * scale,
            height: axFrame.height * scale
        )
    }

    /// CoreGraphics contexts grow y upward. `topLeftRect` is y-down from the top of the image.
    public static func contextRect(topLeftRect: ElementFrame, imageHeight: Double) -> ElementFrame {
        ElementFrame(
            x: topLeftRect.x,
            y: imageHeight - (topLeftRect.y + topLeftRect.height),
            width: topLeftRect.width,
            height: topLeftRect.height
        )
    }

    public static func scale(imagePixels: Double, regionPoints: Double) -> Double {
        guard regionPoints > 0 else { return 1 }
        return imagePixels / regionPoints
    }

    /// Converts a CoreGraphics display rect (origin bottom-left, y up) to a top-left
    /// accessibility origin (y down), using the primary display height in points.
    /// Not executed on macOS in the Linux environment.
    public static func axTopLeft(cgFrame: ElementFrame, primaryHeight: Double) -> (x: Double, y: Double) {
        (cgFrame.x, primaryHeight - (cgFrame.y + cgFrame.height))
    }

    public static func markers(in root: ElementSnapshot, limit: Int) -> (markers: [OverlayMarker], truncated: Bool) {
        var markers: [OverlayMarker] = []
        var truncated = false
        func walk(_ node: ElementSnapshot) {
            if markers.count >= limit {
                truncated = true
                return
            }
            if node.role != "AXApplication", !node.frame.isEmpty {
                markers.append(
                    OverlayMarker(
                        number: markers.count + 1,
                        path: node.path,
                        role: node.role,
                        title: node.title ?? node.label,
                        frame: node.frame
                    )
                )
            }
            for child in node.children {
                walk(child)
            }
        }
        walk(root)
        return (markers, truncated)
    }

    public static func windowFrame(in root: ElementSnapshot, title: String) -> ElementFrame? {
        let wanted = title.lowercased()
        var found: ElementFrame?
        func walk(_ node: ElementSnapshot) {
            if found != nil { return }
            let own = SafetyGuard.containerKind(role: node.role, subrole: node.subrole)
            if own == .window {
                let name = (node.title ?? "").lowercased()
                if name == wanted || name.contains(wanted) {
                    found = node.frame
                    return
                }
            }
            for child in node.children {
                walk(child)
            }
        }
        walk(root)
        return found
    }
}
