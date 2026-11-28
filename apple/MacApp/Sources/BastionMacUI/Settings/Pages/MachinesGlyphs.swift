import Foundation
import IOKit
import SwiftUI

// Card A947. The glyphs of the Machines page, Lucide's as the web draws them
// (lucide-react 1.72, on the grid of 24 with `SettingsPen`): `Monitor` for a
// desktop Mac and `Laptop` for a laptop (the web's `MachinesSection`),
// `MonitorSmartphone` for a machine of no known kind (the web's machine item
// of the status bar, `statusbar/items.tsx`), and `Ellipsis` for a row's menu.
// And what this Mac says of itself: its model and its macOS.

/// The glyph of a machine's row.
enum MachineGlyph: Equatable, Sendable {
    case desktop, laptop, machine
    /// The "…" of a row's menu.
    case more

    /// The glyph in a square of `size`, stroked in `color` as the Settings window's glyphs are. The "…" is filled
    /// too: Lucide's dots are circles of 1 under a line of 2, so the web's are full; a thinner line would leave a
    /// ring (card A951b).
    func view(size: CGFloat, color: Color) -> some View {
        Outline(glyph: self)
            .stroke(color, style: StrokeStyle(lineWidth: DockMetrics.iconStroke * size / 24, lineCap: .round, lineJoin: .round))
            .background(Outline(glyph: self).fill(self == .more ? color : .clear))
            .frame(width: size, height: size)
    }

    private struct Outline: Shape {
        let glyph: MachineGlyph

        func path(in rect: CGRect) -> Path { glyph.path(in: rect) }
    }

    /// The glyph's lines in `rect`, on Lucide's grid of 24.
    func path(in rect: CGRect) -> Path {
        var pen = SettingsPen(rect: rect)
        switch self {
        case .desktop:
            pen.rect(2, 3, 20, 14, radius: 2)
            pen.move(8, 21)
            pen.line(16, 21)
            pen.move(12, 17)
            pen.line(12, 21)
        case .laptop:
            SettingsGlyph.laptop.drawSection(&pen)
        case .machine:
            pen.move(18, 8)
            pen.line(18, 6)
            pen.arc(2, sweep: false, 16, 4)
            pen.line(4, 4)
            pen.arc(2, sweep: false, 2, 6)
            pen.line(2, 13)
            pen.arc(2, sweep: false, 4, 15)
            pen.line(12, 15)
            // `M10 19v-3.96 3.15`: the foot, drawn up and back.
            pen.move(10, 19)
            pen.line(10, 15.04)
            pen.line(10, 18.19)
            pen.move(7, 19)
            pen.line(12, 19)
            pen.rect(16, 12, 6, 10, radius: 2)
        case .more:
            pen.circle(12, 12, 1)
            pen.circle(19, 12, 1)
            pen.circle(5, 12, 1)
        }
        return pen.path
    }
}

/// What this Mac says of itself, for the row of its Local engine. A test gives its own.
struct MachinesThisMac: Equatable, Sendable {
    /// The name of its model as the Mac has it, "MacBook Pro (16-inch, Nov 2024)"; nil when it has none.
    var model: String?
    /// Its system, "macOS 26.1".
    var system: String

    /// This Mac, read once.
    static let current = MachinesThisMac(model: productName(), system: systemName(ProcessInfo.processInfo.operatingSystemVersion))

    /// The model without what follows it in brackets: "MacBook Pro".
    var kind: String? {
        guard let model else { return nil }
        let kind = model.split(separator: "(", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return kind.isEmpty ? nil : kind
    }

    /// A laptop for a MacBook, a desktop for any other model, the machine glyph with no model.
    var glyph: MachineGlyph {
        guard let kind else { return .machine }
        return kind.hasPrefix("MacBook") ? .laptop : .desktop
    }

    /// "macOS 26.1", and its patch when it has one.
    static func systemName(_ version: OperatingSystemVersion) -> String {
        let patch = version.patchVersion > 0 ? ".\(version.patchVersion)" : ""
        return "macOS \(version.majorVersion).\(version.minorVersion)\(patch)"
    }

    /// The `product-name` of the device tree (Apple silicon): the model's name as About This Mac shows it. Nil on
    /// a Mac that has none.
    private static func productName() -> String? {
        let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard product != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(product) }
        guard let data = IORegistryEntryCreateCFProperty(product, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data
        else { return nil }
        let name = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}
