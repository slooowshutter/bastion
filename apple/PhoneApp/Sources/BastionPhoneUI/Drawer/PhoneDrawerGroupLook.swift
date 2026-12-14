import BastionKit
import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The group ID is local to the paired record. A duplicate can keep its
/// existing single menu slot, but neither copy can supply a trusted icon.
@MainActor
struct PhoneDrawerGroupLook {
    let symbol: String
    let color: RGB?

    private var tint: Color { color.map { PhoneTheme.color(hex: $0.hex) } ?? PhoneTheme.Color.soft }

    init(recordID: String, groupID: String, in hosts: [PhoneDrawerGroups]) {
        guard !groupID.isEmpty else {
            symbol = "circle.dashed"
            color = nil
            return
        }
        guard !recordID.isEmpty, hosts.count(where: { $0.recordID == recordID }) == 1,
              let source = hosts.first(where: { $0.recordID.utf8.elementsEqual(recordID.utf8) }),
              !source.duplicateGroups.contains(groupID),
              let group = source.groups.first(where: { $0.groupID.utf8.elementsEqual(groupID.utf8) }) else {
            symbol = "folder"
            color = nil
            return
        }
        symbol = Self.valid(group.glyph) && Self.available(group.glyph) ? group.glyph : "folder"
        color = Self.valid(group.color) ? RGB(hex: group.color) : nil
    }

    private static func valid(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.count <= Limits.workspaceGroupNameMax
            && !text.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.isBidiControl }
    }

    private static func available(_ glyph: String) -> Bool {
        #if os(iOS)
        UIImage(systemName: glyph) != nil
        #elseif os(macOS)
        NSImage(systemSymbolName: glyph, accessibilityDescription: nil) != nil
        #endif
    }

    func heading(_ title: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PhoneTheme.Drawer.rowInset) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(verbatim: title)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    func menuLabel(_ title: String) -> some View {
        Label { Text(verbatim: title) } icon: { menuImage }
    }

    // The native menu takes the image out of its SwiftUI label. Keep the
    // tint on the image while Picker continues to supply the checkmark.
    private var menuImage: Image {
        #if os(iOS)
        if let image = UIImage(systemName: symbol) {
            return Image(uiImage: image.withTintColor(UIColor(tint), renderingMode: .alwaysOriginal))
        }
        #elseif os(macOS)
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [NSColor(tint)])) {
            return Image(nsImage: image)
        }
        #endif
        return Image(systemName: symbol)
    }
}
