import SwiftUI

/// The same chat has the same pixel mark on every screen.
public struct AgentMark: View {
    public nonisolated static let machineSize: CGFloat = 20
    public nonisolated static let machineLimit = 5

    private let id: String
    private let size: CGFloat
    private let ink: Color
    private let top: Color
    private let bottom: Color
    private let border: Color

    public init(id: String, size: CGFloat, ink: Color, top: Color, bottom: Color, border: Color) {
        self.id = id
        self.size = size
        self.ink = ink
        self.top = top
        self.bottom = bottom
        self.border = border
    }

    /// The web's `pattern`: a 3 by 3 mark mirrored left to right, never fewer than five squares. The arithmetic is
    /// JavaScript's (doubles, then `>>> 0`), so a seed gives the web's mark.
    public nonisolated static func pattern(_ id: String) -> [Bool] {
        func uint32(_ value: Double) -> UInt32 { UInt32(truncatingIfNeeded: Int64(value.truncatingRemainder(dividingBy: 4_294_967_296))) }
        var h: UInt32 = 0
        for unit in id.utf16 { h = uint32(Double(h) * 31 + Double(unit)) }
        for k in 0..<64 {
            let bits = (h >> UInt32(k % 26)) & 63
            var cells: [Bool] = []
            for row in 0..<3 {
                let a = (bits >> UInt32(row * 2)) & 1 == 1
                let b = (bits >> UInt32(row * 2 + 1)) & 1 == 1
                cells += [a, b, a]
            }
            if cells.filter({ $0 }).count >= 5 { return cells }
            h = uint32(Double(h) * 1_103_515_245 + 12345)
        }
        return [true, false, true, false, true, false, true, false, true]
    }

    public var body: some View {
        let cells = Self.pattern(id)
        let square: CGFloat = size >= 26 ? 3 : 2.5
        let gap: CGFloat = 1.5
        let radius = size * 0.27
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(border, lineWidth: 1))
            VStack(spacing: gap) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(0..<3, id: \.self) { column in
                            RoundedRectangle(cornerRadius: square / 4)
                                .fill(cells[row * 3 + column] ? ink : Color.clear)
                                .frame(width: square, height: square)
                        }
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
