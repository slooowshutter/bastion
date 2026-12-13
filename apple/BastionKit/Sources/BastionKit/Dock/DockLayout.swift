import CoreGraphics
import Foundation

// Card A903. The dock as plain values: a tree of splits whose leaves are
// groups of tabs. It comes from the spike of card A902 (deleted since),
// with sides that keep their size in points, the tab used before on a close,
// drops on the edges of the whole dock, and a saved file (see `DockStore`).
// Every change is a method of `DockLayout`; the view only draws what it holds.

/// How the children of a split sit: side by side, or one above the other.
public enum DockAxis: String, Codable, Sendable {
    case row, column
}

/// A side of a group. A tab dropped there opens a new group on that side.
public enum DockEdge: String, Codable, Sendable, CaseIterable {
    case left, right, top, bottom

    public var axis: DockAxis { self == .left || self == .right ? .row : .column }
    /// The new group comes before the one it was dropped on.
    public var isLeading: Bool { self == .left || self == .top }
}

/// The size of one child of a split, along the split's axis.
public enum DockExtent: Codable, Equatable, Sendable {
    /// Keeps this length when the dock grows or shrinks.
    case points(Double)
    /// Takes a part of what the points leave, in proportion to the other shares.
    case share(Double)

    private enum Key: String, CodingKey { case points, share }

    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: Key.self)
        if let points = try keys.decodeIfPresent(Double.self, forKey: .points) {
            self = .points(points)
        } else if let share = try keys.decodeIfPresent(Double.self, forKey: .share) {
            self = .share(share)
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "an extent needs \"points\" or \"share\""))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var keys = encoder.container(keyedBy: Key.self)
        switch self {
        case .points(let value): try keys.encode(value, forKey: .points)
        case .share(let value): try keys.encode(value, forKey: .share)
        }
    }

    var value: Double {
        switch self {
        case .points(let value), .share(let value): value
        }
    }

    var isShare: Bool {
        if case .share = self { true } else { false }
    }

    var halved: DockExtent {
        switch self {
        case .points(let value): .points(value / 2)
        case .share(let value): .share(value / 2)
        }
    }
}

/// A leaf of the tree: its tabs in order, the one in front, and the tabs by
/// how lately they were used.
public struct DockGroup: Codable, Equatable, Sendable {
    public var id: String
    public var tabs: [String]
    public var active: String
    /// The tabs of this group, the one used last first. It always holds
    /// exactly the tabs: a decoded list that does not is repaired.
    public private(set) var recent: [String]

    /// A group. Without `recent`, `active` is the last used and the other
    /// tabs follow in order.
    public init(id: String, tabs: [String], active: String, recent: [String]? = nil) {
        self.id = id
        self.tabs = tabs
        self.active = active
        self.recent = DockGroup.repaired(recent ?? [active] + tabs.filter { $0 != active }, for: tabs)
    }

    private enum Key: String, CodingKey { case id, tabs, active, recent }

    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: Key.self)
        let tabs = try keys.decode([String].self, forKey: .tabs)
        let active = try keys.decode(String.self, forKey: .active)
        self.init(
            id: try keys.decode(String.self, forKey: .id), tabs: tabs, active: active,
            recent: try keys.decodeIfPresent([String].self, forKey: .recent))
    }

    public func encode(to encoder: any Encoder) throws {
        var keys = encoder.container(keyedBy: Key.self)
        try keys.encode(id, forKey: .id)
        try keys.encode(tabs, forKey: .tabs)
        try keys.encode(active, forKey: .active)
        try keys.encode(recent, forKey: .recent)
    }

    /// `list` without the ids that are not tabs and without repeats, then the
    /// tabs it lacks in tab order.
    private static func repaired(_ list: [String], for tabs: [String]) -> [String] {
        let known = Set(tabs)
        var seen = Set<String>()
        let kept = (list + tabs).filter { known.contains($0) && seen.insert($0).inserted }
        return kept
    }

    /// Puts `tab` in front, as the tab used last.
    mutating func use(_ tab: String) {
        active = tab
        recent = [tab] + recent.filter { $0 != tab }
    }

    /// Takes `tab` out. The tab used before comes forward when it was in front.
    mutating func remove(_ tab: String) {
        tabs.removeAll { $0 == tab }
        recent.removeAll { $0 == tab }
        if active == tab, let next = recent.first { active = next }
    }
}

/// Children side by side or stacked, each with its size.
public struct DockSplit: Codable, Equatable, Sendable {
    public var axis: DockAxis
    public var children: [DockNode]
    /// The size of each child, in order. As many as the children.
    public var extents: [DockExtent]

    public init(axis: DockAxis, children: [DockNode], extents: [DockExtent]) {
        self.axis = axis
        self.children = children
        self.extents = extents
    }
}

public indirect enum DockNode: Equatable, Sendable {
    case group(DockGroup)
    case split(DockSplit)
}

/// The room of one group on the screen.
public struct DockPlaced: Equatable, Sendable {
    public let id: String
    public let rect: CGRect
}

/// The space between two children of a split, where a drag resizes them.
public struct DockSash: Equatable, Sendable {
    /// The child indices from the root down to the split.
    public let path: [Int]
    /// The sash sits between visible children `index` and `index + 1`.
    public let index: Int
    public let axis: DockAxis
    public let rect: CGRect
    /// The room of the split's children, without its gaps, in points.
    public let length: Double
}

/// Where everything of a layout goes in a rectangle.
public struct DockPlacement: Equatable, Sendable {
    public var groups: [DockPlaced]
    public var sashes: [DockSash]

    public init(groups: [DockPlaced] = [], sashes: [DockSash] = []) {
        self.groups = groups
        self.sashes = sashes
    }

    public func rect(of group: String) -> CGRect? {
        groups.first { $0.id == group }?.rect
    }
}

/// The whole dock: what is open, where, and which group fills the dock.
public struct DockLayout: Codable, Equatable, Sendable {
    public private(set) var root: DockNode?
    /// The group that fills the whole dock, if one is maximized.
    public private(set) var maximized: String?
    /// The number of the next new group, so an id is never used twice.
    private var nextGroup = 1

    /// The default widths and height of the web's `buildDefault`, in points.
    public static let leftWidth = 272.0
    public static let rightWidth = 470.0
    public static let bottomHeight = 250.0
    /// No group is placed smaller than this along its split, in points.
    public static let minimumGroup = 100.0
    /// The length of a group dropped on the left or right edge of the whole dock.
    public static let dockEdgeWidth = 300.0
    /// The length of a group dropped on the top or bottom edge of the whole dock.
    public static let dockEdgeHeight = 250.0

    /// An empty dock.
    public init() {}

    /// The first layout, and the one "Reset the layout" goes back to (the
    /// web's `buildDefault`): `left` 272 points wide, `middle` in the rest,
    /// `right` 470 points wide, with `bottom` 250 points high under its tools.
    /// The first tab of each group is in front. An empty list makes no group.
    public static func standard(left: [String], middle: [String], right: [String], bottom: [String]) -> DockLayout {
        var layout = DockLayout()
        func group(_ tabs: [String]) -> DockNode {
            guard let first = tabs.first else { return .group(DockGroup(id: "", tabs: [], active: "")) }
            return .group(layout.newGroup(tabs, active: first))
        }
        let nodes = [left, middle, right, bottom].map(group)
        let tools = DockNode.split(DockSplit(axis: .column, children: [nodes[2], nodes[3]], extents: [.share(1), .points(bottomHeight)]))
        let row = DockSplit(
            axis: .row, children: [nodes[0], nodes[1], tools],
            extents: [.points(leftWidth), .share(1), .points(rightWidth)])
        layout.root = DockNode.split(row).cleaned()
        return layout
    }

    private enum Key: String, CodingKey { case root, maximized, nextGroup }

    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: Key.self)
        root = try keys.decodeIfPresent(DockNode.self, forKey: .root)
        maximized = try keys.decodeIfPresent(String.self, forKey: .maximized)
        let saved = try keys.decodeIfPresent(Int.self, forKey: .nextGroup) ?? 1
        // A file written by hand may name groups past its counter.
        let used = groups.compactMap { $0.id.hasPrefix("g") ? Int($0.id.dropFirst()) : nil }.max() ?? 0
        nextGroup = max(saved, used + 1)
    }

    public func encode(to encoder: any Encoder) throws {
        var keys = encoder.container(keyedBy: Key.self)
        try keys.encodeIfPresent(root, forKey: .root)
        try keys.encodeIfPresent(maximized, forKey: .maximized)
        try keys.encode(nextGroup, forKey: .nextGroup)
    }

    // MARK: Reading

    /// Every group, in the order of the tree.
    public var groups: [DockGroup] { root?.groups ?? [] }

    /// Every open panel.
    public var panels: [String] { groups.flatMap(\.tabs) }

    public func group(_ id: String) -> DockGroup? {
        groups.first { $0.id == id }
    }

    public func group(holding panel: String) -> DockGroup? {
        groups.first { $0.tabs.contains(panel) }
    }

    /// True when a dock can draw it: every split has two children or more and
    /// a size above zero for each, every group has tabs, its tab in front is
    /// one of them and `recent` holds exactly them, and no panel or group id
    /// is there twice. A saved file is checked with it before it is used.
    public var isSound: Bool {
        func sound(_ node: DockNode) -> Bool {
            switch node {
            case .group(let group):
                return group.tabs.contains(group.active) && Set(group.recent) == Set(group.tabs)
                    && group.recent.count == group.tabs.count
            case .split(let split):
                return split.children.count >= 2 && split.extents.count == split.children.count
                    && split.extents.allSatisfy { $0.value > 0 && $0.value.isFinite } && split.children.allSatisfy(sound)
            }
        }
        let ids = groups.map(\.id)
        return (root.map(sound) ?? true) && Set(panels).count == panels.count && Set(ids).count == ids.count
            && (maximized.map { group($0) != nil } ?? true)
    }

    /// Where each group and sash goes in `rect`, with `gap` points between
    /// groups. Edges fall on whole points. A maximized group takes all of it.
    public func placement(in rect: CGRect, gap: Double) -> DockPlacement {
        placement(in: rect, gap: gap, hiding: nil)
    }

    /// Projects the visible groups without closing tabs or collapsing their
    /// parents. Sash paths still address the original tree.
    public func placement(in rect: CGRect, gap: Double, hiding hidden: String?) -> DockPlacement {
        placement(in: rect, gap: gap, hidingGroups: hidden.map { [$0] } ?? [])
    }

    public func placement(in rect: CGRect, gap: Double, hidingGroups hidden: Set<String>) -> DockPlacement {
        var out = DockPlacement()
        guard let root else { return out }
        if let maximized, !hidden.contains(maximized), group(maximized) != nil {
            out.groups = [DockPlaced(id: maximized, rect: rect)]
            return out
        }
        root.place(in: rect, path: [], gap: gap, hiding: hidden, into: &out)
        return out
    }

    public func resized(_ sash: DockSash, by delta: Double, hiding hidden: String?) -> DockLayout {
        resized(sash, by: delta, hidingGroups: hidden.map { [$0] } ?? [])
    }

    /// The sash indexes visible neighbors. Preserve the extents of every hidden subtree.
    public func resized(_ sash: DockSash, by delta: Double, hidingGroups hidden: Set<String>) -> DockLayout {
        var result = self
        result.root = root?.updatingSplit(at: sash.path[...]) { original in
            guard original.children.count == original.extents.count else { return }
            let (shown, slots) = original.omitting(hidden)
            var visible = shown
            visible.resize(sash: sash.index, by: delta, minimum: Self.minimumGroup, room: sash.length)
            for (slot, extent) in zip(slots, visible.extents) { original.extents[slot] = extent }
        }
        return result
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
            $0.use(panel)
        }
    }

    /// Brings `panel` to the front of its group, as the tab used last.
    public mutating func activate(_ panel: String) {
        guard let id = group(holding: panel)?.id else { return }
        root = root?.updating(id) { $0.use(panel) }
    }

    /// Closes `panel`. The tab used before comes forward when it was in
    /// front. An empty group goes away, and a split left with one child is
    /// replaced by that child.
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
            $0.use(panel)
        }
        finish()
    }

    /// Moves `panel` into a new group on the `edge` side of the group
    /// `target`. The two divide the room of `target` in halves: two equal
    /// extents of the kind of the target's when it sits in a split of that
    /// axis, else a new split takes its extent and holds two `share(1)`. A
    /// group's only tab dropped on its own edge changes nothing.
    public mutating func move(_ panel: String, to target: String, edge: DockEdge) {
        guard let source = group(holding: panel), group(target) != nil else { return }
        if source.id == target, source.tabs.count == 1 { return }
        take(panel)
        let fresh = DockNode.group(newGroup([panel], active: panel))
        root = root?.addingBeside(target, fresh, edge: edge)
        finish()
    }

    /// Moves `panel` into a new group as long as the whole dock on the `edge`
    /// side. When the root is a split of that axis the group joins it at the
    /// start or the end, else a new root split holds the group and the old
    /// root. The group is `dockEdgeWidth` points on the left or right and
    /// `dockEdgeHeight` on top or at the bottom. The only tab of the only
    /// group changes nothing.
    public mutating func move(_ panel: String, toDockEdge edge: DockEdge) {
        guard let source = group(holding: panel) else { return }
        if groups.count == 1, source.tabs.count == 1 { return }
        take(panel)
        root = root?.cleaned()
        let fresh = DockNode.group(newGroup([panel], active: panel))
        let length = DockExtent.points(edge.axis == .row ? DockLayout.dockEdgeWidth : DockLayout.dockEdgeHeight)
        switch root {
        case .split(var split)? where split.axis == edge.axis && split.extents.count == split.children.count:
            if edge.isLeading {
                split.children.insert(fresh, at: 0)
                split.extents.insert(length, at: 0)
            } else {
                // The old last child was "the rest"; it stays so as a share.
                if !split.extents.contains(where: \.isShare), !split.extents.isEmpty { split.extents[split.extents.count - 1] = .share(1) }
                split.children.append(fresh)
                split.extents.append(length)
            }
            root = .split(split)
        case let old?:
            let rest = DockExtent.share(1)
            root = .split(DockSplit(
                axis: edge.axis, children: edge.isLeading ? [fresh, old] : [old, fresh],
                extents: edge.isLeading ? [length, rest] : [rest, length]))
        case nil:
            root = fresh
        }
        finish()
    }

    /// Moves the sash between child `sash` and `sash + 1` of the split at
    /// `path` by `delta` points. Between a `points` child and a `share` child
    /// the `points` child changes; between two `points` children one grows
    /// and the other shrinks; between two `share` children the shares move by
    /// the same amount of room. Neither side goes under `minimum` points.
    /// `room` is the room of the split's children (`DockSash.length`): two shares
    /// cannot be turned into points without it, so they stay as they are when
    /// it is nil, and with it a `points` child also leaves each `share` child
    /// `minimum`. A path or a sash that is not there changes nothing.
    public mutating func resize(at path: [Int], sash: Int, by delta: Double, minimum: Double, room: Double? = nil) {
        root = root?.updatingSplit(at: path[...]) { split in
            split.resize(sash: sash, by: delta, minimum: minimum, room: room)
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

    private mutating func newGroup(_ tabs: [String], active: String) -> DockGroup {
        defer { nextGroup += 1 }
        return DockGroup(id: "g\(nextGroup)", tabs: tabs, active: active)
    }

    /// Takes `panel` out of its group. The tab used before comes to the front
    /// when it was in front. The group stays, even empty, until `finish`, so
    /// an id taken before is still there.
    private mutating func take(_ panel: String) {
        guard let id = group(holding: panel)?.id else { return }
        root = root?.updating(id) { $0.remove(panel) }
    }

    private mutating func finish() {
        root = root?.cleaned()
        if let maximized, group(maximized) == nil { self.maximized = nil }
    }
}

extension DockSplit {
    fileprivate func omitting(_ hidden: Set<String>) -> (DockSplit, [Int]) {
        let all = Array(children.indices)
        guard !hidden.isEmpty else { return (self, all) }
        let slots = all.filter { index in children[index].groups.contains { !hidden.contains($0.id) } }
        guard slots.count != all.count else { return (self, all) }
        let sizes = children.count == extents.count ? slots.map { extents[$0] } : slots.map { _ in .share(1) }
        return (DockSplit(axis: axis, children: slots.map { children[$0] }, extents: sizes), slots)
    }

    /// The extents as placement reads them: when no child is a `share`, the
    /// last one takes the rest. Always as many as the children.
    var effective: [DockExtent] {
        guard extents.count == children.count else { return children.map { _ in .share(1) } }
        if extents.contains(where: \.isShare) { return extents }
        return extents.dropLast() + [.share(1)]
    }

    /// The length of each child in `room` points (the gaps already taken out).
    func lengths(room: Double) -> [Double] {
        let count = children.count
        let minimum = DockLayout.minimumGroup
        let equal = [Double](repeating: max(room, 0) / Double(max(count, 1)), count: count)
        guard room >= Double(count) * minimum, extents.count == count else { return equal }
        let kinds = effective
        let shares = kinds.filter(\.isShare)
        var lengths = kinds.map { kind -> Double in if case .points(let value) = kind { value } else { 0 } }
        // The points shrink in one proportion until every share has its
        // minimum; a child that would fall under it keeps it, and the others
        // shrink a little more.
        var pinned = Set<Int>()
        while true {
            let free = kinds.indices.filter { !kinds[$0].isShare && !pinned.contains($0) }
            let wanted = free.reduce(0) { $0 + lengths[$1] }
            let left = room - Double(pinned.count) * minimum - Double(shares.count) * minimum
            guard wanted > left else { break }
            let scale = left / wanted
            let under = free.filter { lengths[$0] * scale < minimum }
            if under.isEmpty {
                for index in free { lengths[index] *= scale }
                break
            }
            for index in under {
                pinned.insert(index)
                lengths[index] = minimum
            }
        }
        let taken = kinds.indices.filter { !kinds[$0].isShare }.reduce(0) { $0 + lengths[$1] }
        let total = shares.reduce(0) { $0 + $1.value }
        for index in kinds.indices where kinds[index].isShare {
            lengths[index] = (room - taken) * kinds[index].value / total
        }
        return lengths
    }

    mutating func resize(sash: Int, by delta: Double, minimum: Double, room: Double?) {
        guard sash >= 0, sash + 1 < children.count, extents.count == children.count else { return }
        let kinds = effective
        let other = kinds.indices.filter { $0 != sash && $0 != sash + 1 }
        let shareCount = Double(kinds.filter(\.isShare).count)
        let pointsElsewhere = other.reduce(0.0) { sum, index in
            if case .points(let value) = kinds[index] { sum + value } else { sum }
        }
        // The most a points child may have, so that each share keeps `minimum`.
        func ceiling() -> Double {
            guard let room else { return .infinity }
            return max(room - pointsElsewhere - shareCount * minimum, minimum)
        }
        switch (kinds[sash], kinds[sash + 1]) {
        case (.points(let first), .points(let second)):
            let pair = first + second
            guard pair >= 2 * minimum else { return }
            let new = min(max(first + delta, minimum), pair - minimum)
            extents[sash] = .points(new)
            extents[sash + 1] = .points(pair - new)
        case (.points(let first), .share):
            extents[sash] = .points(min(max(first + delta, minimum), ceiling()))
        case (.share, .points(let second)):
            extents[sash + 1] = .points(min(max(second - delta, minimum), ceiling()))
        case (.share(let first), .share(let second)):
            let total = kinds.filter(\.isShare).reduce(0) { $0 + $1.value }
            guard let room, room - pointsElsewhere > 0, total > 0 else { return }
            let perShare = (room - pointsElsewhere) / total
            let least = minimum / perShare
            let pair = first + second
            guard pair >= 2 * least else { return }
            let new = min(max(first + delta / perShare, least), pair - least)
            extents[sash] = .share(new)
            extents[sash + 1] = .share(pair - new)
        }
    }
}

extension DockNode {
    var groups: [DockGroup] {
        switch self {
        case .group(let group): [group]
        case .split(let split): split.children.flatMap(\.groups)
        }
    }

    /// This tree with the group `id` replaced by what `change` makes of it.
    func replacing(_ id: String, _ change: (DockNode) -> DockNode) -> DockNode {
        switch self {
        case .group(let group):
            return group.id == id ? change(self) : self
        case .split(var split):
            split.children = split.children.map { $0.replacing(id, change) }
            return .split(split)
        }
    }

    func updating(_ id: String, _ change: (inout DockGroup) -> Void) -> DockNode {
        replacing(id) { node in
            guard case .group(var group) = node else { return node }
            change(&group)
            return .group(group)
        }
    }

    func updatingSplit(at path: ArraySlice<Int>, _ change: (inout DockSplit) -> Void) -> DockNode {
        guard case .split(var split) = self else { return self }
        if let first = path.first {
            guard split.children.indices.contains(first) else { return self }
            split.children[first] = split.children[first].updatingSplit(at: path.dropFirst(), change)
        } else {
            change(&split)
        }
        return .split(split)
    }

    fileprivate func isGroup(_ id: String) -> Bool {
        if case .group(let group) = self { group.id == id } else { false }
    }

    /// This tree with `fresh` beside the group `id` on `edge`, as `move(_:to:edge:)` says.
    func addingBeside(_ id: String, _ fresh: DockNode, edge: DockEdge) -> DockNode {
        switch self {
        case .group(let group):
            guard group.id == id else { return self }
            return .split(DockSplit(
                axis: edge.axis, children: edge.isLeading ? [fresh, self] : [self, fresh],
                extents: [.share(1), .share(1)]))
        case .split(var split):
            if split.axis == edge.axis, split.extents.count == split.children.count,
               let index = split.children.firstIndex(where: { $0.isGroup(id) }) {
                let half = split.extents[index].halved
                let near = split.children[index]
                split.children.replaceSubrange(index...index, with: edge.isLeading ? [fresh, near] : [near, fresh])
                split.extents.replaceSubrange(index...index, with: [half, half])
            } else {
                split.children = split.children.map { $0.addingBeside(id, fresh, edge: edge) }
            }
            return .split(split)
        }
    }

    /// This tree with no empty group, no split of one child (the child takes
    /// its extent) and no split inside a split of the same axis (its children
    /// join the outer one). A child that goes leaves its room to the one
    /// before it, else to the one after, when both are shares; a points child
    /// that goes leaves nothing, the shares take the room. Nil when nothing
    /// is left.
    func cleaned() -> DockNode? {
        switch self {
        case .group(let group):
            return group.tabs.isEmpty ? nil : self
        case .split(let split):
            var kept: [(node: DockNode, extent: DockExtent)] = []
            var carried = 0.0
            for (child, extent) in zip(split.children, split.extents) {
                guard let child = child.cleaned() else {
                    if case .share(let value) = extent {
                        if let last = kept.last, case .share(let before) = last.extent {
                            kept[kept.count - 1].extent = .share(before + value)
                        } else if kept.isEmpty {
                            carried += value
                        }
                    }
                    continue
                }
                var extent = extent
                if carried > 0, case .share(let value) = extent { extent = .share(value + carried) }
                carried = 0
                if case .split(let inner) = child, inner.axis == split.axis, inner.extents.count == inner.children.count {
                    kept += zip(inner.children, inner.joined(into: extent)).map { ($0, $1) }
                } else {
                    kept.append((child, extent))
                }
            }
            if kept.count < 2 { return kept.first?.node }
            return .split(DockSplit(axis: split.axis, children: kept.map(\.node), extents: kept.map(\.extent)))
        }
    }

    func place(in rect: CGRect, path: [Int], gap: Double, hiding hidden: Set<String>, into out: inout DockPlacement) {
        switch self {
        case .group(let group):
            guard !hidden.contains(group.id) else { return }
            out.groups.append(DockPlaced(id: group.id, rect: rect))
        case .split(let original):
            let (split, slots) = original.omitting(hidden)
            guard !slots.isEmpty else { return }
            let row = split.axis == .row
            let room = max(Double(row ? rect.width : rect.height) - gap * Double(split.children.count - 1), 0)
            let lengths = split.lengths(room: room)
            var position = Double(row ? rect.minX : rect.minY)
            for (index, child) in split.children.enumerated() {
                let start = position.rounded()
                let end = (position + lengths[index]).rounded()
                let part = row
                    ? CGRect(x: start, y: rect.minY, width: end - start, height: rect.height)
                    : CGRect(x: rect.minX, y: start, width: rect.width, height: end - start)
                let slot = slots[index]
                child.place(in: part, path: path + [slot], gap: gap, hiding: hidden, into: &out)
                position += lengths[index] + gap
                guard index < split.children.count - 1 else { continue }
                let next = position.rounded()
                let between = row
                    ? CGRect(x: end, y: rect.minY, width: next - end, height: rect.height)
                    : CGRect(x: rect.minX, y: end, width: rect.width, height: next - end)
                out.sashes.append(DockSash(path: path, index: index, axis: split.axis, rect: between, length: room))
            }
        }
    }
}

extension DockSplit {
    /// The extents of these children when the split moves into a split of
    /// its axis, in the place of a child of extent `outer`. Under a share
    /// they keep their proportions inside it; under points the shares become
    /// points so that the whole stays as long as it was.
    func joined(into outer: DockExtent) -> [DockExtent] {
        let kinds = effective
        let shares = kinds.filter(\.isShare).reduce(0) { $0 + $1.value }
        switch outer {
        case .share(let whole):
            return kinds.map { kind in
                if case .share(let value) = kind { .share(value / shares * whole) } else { kind }
            }
        case .points(let whole):
            let fixed = kinds.reduce(0.0) { sum, kind in if case .points(let value) = kind { sum + value } else { sum } }
            let rest = max(whole - fixed, Double(kinds.filter(\.isShare).count) * DockLayout.minimumGroup)
            return kinds.map { kind in
                if case .share(let value) = kind { .points(rest * value / shares) } else { kind }
            }
        }
    }
}

extension DockNode: Codable {
    private enum Key: String, CodingKey { case axis }

    // A group is written as its own fields and a split as its own, so a saved
    // layout reads like the tree. Only a split has an axis.
    public init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: Key.self)
        self = keys.contains(.axis) ? .split(try DockSplit(from: decoder)) : .group(try DockGroup(from: decoder))
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .group(let group): try group.encode(to: encoder)
        case .split(let split): try split.encode(to: encoder)
        }
    }
}
