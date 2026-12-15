import Foundation

/// Geometry is shared across connections. Each open console keeps its own live split.
struct DataConsoleSplit {
    static let key = "bastion.data.console.split"
    private let defaults: UserDefaults
    private var shares: [String: Double]

    init(defaults: UserDefaults = SettingsDefaults.app()) {
        self.defaults = defaults
        shares = Self.read(defaults)
    }

    private static func read(_ defaults: UserDefaults) -> [String: Double] {
        let saved = defaults.object(forKey: key) as? [String: Any]
        var result: [String: Double] = [:]
        for axis in ["across", "down"] {
            if let value = saved?[axis] as? Double, value.isFinite, value > 0, value < 1 {
                result[axis] = value
            }
        }
        return result
    }

    func edge(horizontal: Bool, length: CGFloat, minimum: CGFloat, position: CGFloat? = nil) -> CGFloat {
        let share = CGFloat(shares[horizontal ? "across" : "down"] ?? 0.5)
        return min(length - minimum, max(minimum, position ?? length * share))
    }

    mutating func resize(horizontal: Bool, position: CGFloat, length: CGFloat, minimum: CGFloat) {
        guard position.isFinite, length.isFinite, length > minimum * 2 else { return }
        let axis = horizontal ? "across" : "down"
        let share = Double(edge(horizontal: horizontal, length: length, minimum: minimum, position: position) / length)
        guard share > 0, share < 1, shares[axis] != share else { return }
        shares[axis] = share
        // A different window may have adjusted the other axis since this one opened.
        var saved = Self.read(defaults)
        saved[axis] = share
        defaults.set(saved, forKey: Self.key)
    }
}
