import CoreGraphics
import Foundation

// The dock as plain values (card A902): a tree of splits whose leaves are
// groups of tabs. No AppKit, so the real card can move it into PitwallKit and
// the iPhone app can read a saved layout. Every change is a method of
// `Layout`; the view only draws what it holds.

/// How the children of a split sit: side by side, or one above the other.
public enum Axis: String, Codable, Sendable {
    case row, column
}

/// A side of a group. A tab dropped there opens a new group on that side.
public enum Edge: String, Codable, Sendable, CaseIterable {
    case left, right, top, bottom

    public var axis: Axis { self == .left || self == .right ? .row : .column }
    /// The new group comes before the one it was dropped on.
    public var isLeading: Bool { self == .left || self == .top }
}

/// A leaf of the tree: its tabs in order, and the one in front.
public struct Group: Codable, Equatable, Sendable {
    public var id: String
    public var tabs: [String]
    public var active: String
}

/// Children side by side or stacked, each with its share of the room.
public struct Split: Codable, Equatable, Sendable {
    public var axis: Axis
    public var children: [Node]
    /// The share of each child, in order. They add up to 1.
    public var fractions: [Double]
}

public indirect enum Node: Equatable, Sendable {
    case group(Group)
    case split(Split)
}

/// The room of one group on the screen.
public struct Placed: Equatable, Sendable {
    public let id: String
    public let rect: CGRect
}

/// The space between two children of a split, where a drag resizes them.
public struct Sash: Equatable, Sendable {
    /// The child indices from the root down to the split.
    public let path: [Int]
    /// The sash sits between child `index` and child `index + 1`.
    public let index: Int
    public let axis: Axis
    public let rect: CGRect
    /// The room of the split's children, without its gaps: a drag of one
    /// point moves a share of `1 / length`.
    public let length: Double
}

/// Where everything of a layout goes in a rectangle.
public struct Placement: Equatable, Sendable {
    public var groups: [Placed]
    public var sashes: [Sash]

    public init(groups: [Placed] = [], sashes: [Sash] = []) {
        self.groups = groups
        self.sashes = sashes
    }

    public func rect(of group: String) -> CGRect? {
        groups.first { $0.id == group }?.rect
    }
}

/// The whole dock: what is open, where, and which group fills the dock.
public struct Layout: Codable, Equatable, Sendable {
    public private(set) var root: Node?
    /// The group that fills the whole dock, if one is maximized.
    public private(set) var maximized: String?
    /// The number of the next new group, so an id is never used twice.
    private var nextGroup = 1

    /// The default widths and height of the web's `buildDefault`, in points.
    public static let leftWidth = 272.0
    public static let rightWidth = 470.0
    public static let bottomHeight = 250.0

    /// An empty dock.
    public init() {}

    /// The first layout, and the one "Reset the layout" goes back to (the
    /// web's `buildDefault`): `left` 272 points wide, `middle` in the rest,
    /// `right` 470 points wide over `bottom` 250 points high. The first tab of
    /// each group is in front. `size` is the inside of the dock and `gap` the
    /// space between groups, so those lengths come out exact. An empty list
    /// makes no group.
    public static func standard(left: [String], middle: [String], right: [String], bottom: [String], size: CGSize, gap: Double) -> Layout {
        var layout = Layout()
        func group(_ tabs: [String]) -> Node {
            guard let first = tabs.first else { return .group(Group(id: "", tabs: [], active: "")) }
            return .group(layout.newGroup(tabs, active: first))
        }
        let nodes = [left, middle, right, bottom].map(group)
        let wide = max(Double(size.width) - 2 * gap, 1)
        let high = max(Double(size.height) - gap, 1)
        let sides = (leftWidth + rightWidth) / wide
        // A window too narrow for both sides shares it out instead.
        let scale = sides > 0.8 ? 0.8 / sides : 1
        let under = min(bottomHeight / high, 0.5)
        let tools = Node.split(Split(axis: .column, children: [nodes[2], nodes[3]], fractions: [1 - under, under]))
        let row = Split(
            axis: .row, children: [nodes[0], nodes[1], tools],
            fractions: [leftWidth / wide * scale, 1 - sides * scale, rightWidth / wide * scale])
        layout.root = Node.split(row).cleaned()
        return layout
    }

    // MARK: Reading

    /// Every group, in the order of the tree.
    public var groups: [Group] { root?.groups ?? [] }

    /// Every open panel.
    public var panels: [String] { groups.flatMap(\.tabs) }

    public func group(_ id: String) -> Group? {
        groups.first { $0.id == id }
    }

    public func group(holding panel: String) -> Group? {
        groups.first { $0.tabs.contains(panel) }
    }

    /// True when a dock can draw it: every split has two children or more and
    /// a share for each, every group has tabs and its tab in front is one of
    /// them, and no panel or group id is there twice. A saved file is checked
    /// with it before it is used.
    public var isSound: Bool {
        func sound(_ node: Node) -> Bool {
            switch node {
            case .group(let group): return group.tabs.contains(group.active)
            case .split(let split):
                return split.children.count >= 2 && split.fractions.count == split.children.count
                    && split.fractions.allSatisfy { $0 > 0 } && split.children.allSatisfy(sound)
            }
        }
        let ids = groups.map(\.id)
        return (root.map(sound) ?? true) && Set(panels).count == panels.count && Set(ids).count == ids.count
            && (maximized.map { group($0) != nil } ?? true)
    }

    /// Where each group and sash goes in `rect`, with `gap` points between
    /// groups. Edges fall on whole points. A maximized group takes all of it.
    public func placement(in rect: CGRect, gap: Double) -> Placement {
        var out = Placement()
        guard let root else { return out }
        if let maximized, group(maximized) != nil {
            out.groups = [Placed(id: maximized, rect: rect)]
            return out
        }
        root.place(in: rect, path: [], gap: gap, into: &out)
        return out
    }

    // MARK: Changing

    /// Opens `panel` at the end of the group `target`, else of the maximized
    /// group, else of the first group, and brings it to the front. A panel
    /// that is open already only comes to the front.
    public mutating func add(_ panel: String, to target: String? = nil) {
        if group(holding: panel) != nil { return activate(panel) }
        guard let id = target.flatMap({ group($0)?.id }) ?? maximized ?? groups.first?.id else {
            root = .group(newGroup([panel], active: panel))
            return
        }
        root = root?.updating(id) {
            $0.tabs.append(panel)
            $0.active = panel
        }
    }

    /// Brings `panel` to the front of its group.
    public mutating func activate(_ panel: String) {
        guard let id = group(holding: panel)?.id else { return }
        root = root?.updating(id) { $0.active = panel }
    }

    /// Closes `panel`. An empty group goes away, and a split left with one
    /// child is replaced by that child.
    public mutating func close(_ panel: String) {
        take(panel)
        finish()
    }

    /// Moves `panel` into the group `target` at `index` of its tabs (the
    /// index before the move, as the tab bar shows it), in front.
    public mutating func move(_ panel: String, to target: String, at index: Int) {
        guard let source = group(holding: panel), group(target) != nil else { return }
        var at = index
        if source.id == target, let old = source.tabs.firstIndex(of: panel), old < index { at -= 1 }
        take(panel)
        root = root?.updating(target) {
            $0.tabs.insert(panel, at: min(max(at, 0), $0.tabs.count))
            $0.active = panel
        }
        finish()
    }

    /// Moves `panel` into a new group on the `edge` side of the group
    /// `target`. The two share the room of `target` in halves. A group's only
    /// tab dropped on its own edge changes nothing.
    public mutating func move(_ panel: String, to target: String, edge: Edge) {
        guard let source = group(holding: panel), group(target) != nil else { return }
        if source.id == target, source.tabs.count == 1 { return }
        take(panel)
        let fresh = Node.group(newGroup([panel], active: panel))
        root = root?.replacing(target) { near in
            .split(Split(axis: edge.axis, children: edge.isLeading ? [fresh, near] : [near, fresh], fractions: [0.5, 0.5]))
        }
        finish()
    }

    /// Moves the sash between child `sash` and `sash + 1` of the split at
    /// `path` by `delta`, a share of the split's room. Neither child gets a
    /// share under `minimum`. A path or a sash that is not there changes
    /// nothing.
    public mutating func resize(at path: [Int], sash: Int, by delta: Double, minimum: Double) {
        root = root?.updatingSplit(at: path[...]) { split in
            guard sash >= 0, sash + 1 < split.fractions.count else { return }
            let pair = split.fractions[sash] + split.fractions[sash + 1]
            guard pair >= 2 * minimum else { return }
            let first = min(max(split.fractions[sash] + delta, minimum), pair - minimum)
            split.fractions[sash] = first
            split.fractions[sash + 1] = pair - first
        }
    }

    /// Lets the group `id` fill the whole dock.
    public mutating func maximize(_ id: String) {
        guard group(id) != nil else { return }
        maximized = id
    }

    /// Shows every group again.
    public mutating func restore() {
        maximized = nil
    }

    // MARK: Inside

    private mutating func newGroup(_ tabs: [String], active: String) -> Group {
        defer { nextGroup += 1 }
        return Group(id: "g\(nextGroup)", tabs: tabs, active: active)
    }

    /// Takes `panel` out of its group. The tab that takes its place comes to
    /// the front, else the one before it. The group stays, even empty, until
    /// `finish`, so an id taken before is still there.
    private mutating func take(_ panel: String) {
        guard let id = group(holding: panel)?.id else { return }
        root = root?.updating(id) { group in
            guard let index = group.tabs.firstIndex(of: panel) else { return }
            group.tabs.remove(at: index)
            if group.active == panel, !group.tabs.isEmpty { group.active = group.tabs[min(index, group.tabs.count - 1)] }
        }
    }

    private mutating func finish() {
        root = root?.cleaned()
        if let maximized, group(maximized) == nil { self.maximized = nil }
    }
}

extension Node {
    var groups: [Group] {
        switch self {
        case .group(let group): [group]
        case .split(let split): split.children.flatMap(\.groups)
        }
    }

    /// This tree with the group `id` replaced by what `change` makes of it.
    func replacing(_ id: String, _ change: (Node) -> Node) -> Node {
        switch self {
        case .group(let group):
            return group.id == id ? change(self) : self
        case .split(var split):
            split.children = split.children.map { $0.replacing(id, change) }
            return .split(split)
        }
    }

    func updating(_ id: String, _ change: (inout Group) -> Void) -> Node {
        replacing(id) { node in
            guard case .group(var group) = node else { return node }
            change(&group)
            return .group(group)
        }
    }

    func updatingSplit(at path: ArraySlice<Int>, _ change: (inout Split) -> Void) -> Node {
        guard case .split(var split) = self else { return self }
        if let first = path.first {
            guard split.children.indices.contains(first) else { return self }
            split.children[first] = split.children[first].updatingSplit(at: path.dropFirst(), change)
        } else {
            change(&split)
        }
        return .split(split)
    }

    /// This tree with no empty group, no split of one child (the child takes
    /// its place) and no split inside a split of the same axis (its children
    /// join the outer one). A child that goes leaves its room to the one
    /// before it, else to the one after, as VS Code does. Nil when nothing is
    /// left.
    func cleaned() -> Node? {
        switch self {
        case .group(let group):
            return group.tabs.isEmpty ? nil : self
        case .split(let split):
            var kept: [(node: Node, share: Double)] = []
            var carried = 0.0
            for (child, share) in zip(split.children, split.fractions) {
                guard let child = child.cleaned() else {
                    if kept.isEmpty { carried += share } else { kept[kept.count - 1].share += share }
                    continue
                }
                let total = share + carried
                carried = 0
                if case .split(let inner) = child, inner.axis == split.axis {
                    kept += zip(inner.children, inner.fractions).map { ($0, $1 * total) }
                } else {
                    kept.append((child, total))
                }
            }
            if kept.count < 2 { return kept.first?.node }
            let sum = kept.reduce(0) { $0 + $1.share }
            return .split(Split(axis: split.axis, children: kept.map(\.node), fractions: kept.map { $0.share / sum }))
        }
    }

    func place(in rect: CGRect, path: [Int], gap: Double, into out: inout Placement) {
        switch self {
        case .group(let group):
            out.groups.append(Placed(id: group.id, rect: rect))
        case .split(let split):
            let row = split.axis == .row
            let room = Double(row ? rect.width : rect.height) - gap * Double(split.children.count - 1)
            var position = Double(row ? rect.minX : rect.minY)
            for (index, child) in split.children.enumerated() {
                let start = position.rounded()
                let end = (position + room * split.fractions[index]).rounded()
                let part = row
                    ? CGRect(x: start, y: rect.minY, width: end - start, height: rect.height)
                    : CGRect(x: rect.minX, y: start, width: rect.width, height: end - start)
                child.place(in: part, path: path + [index], gap: gap, into: &out)
                position += room * split.fractions[index] + gap
                guard index < split.children.count - 1 else { continue }
                let next = position.rounded()
                let between = row
                    ? CGRect(x: end, y: rect.minY, width: next - end, height: rect.height)
                    : CGRect(x: rect.minX, y: end, width: rect.width, height: next - end)
                out.sashes.append(Sash(path: path, index: index, axis: split.axis, rect: between, length: room))
            }
        }
    }
}

extension Node: Codable {
    private enum Key: String, CodingKey { case axis }

    // A group is written as its own fields and a split as its own, so a saved
    // layout reads like the tree. Only a split has an axis.
    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: Key.self)
        self = keys.contains(.axis) ? .split(try Split(from: decoder)) : .group(try Group(from: decoder))
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .group(let group): try group.encode(to: encoder)
        case .split(let split): try split.encode(to: encoder)
        }
    }
}
