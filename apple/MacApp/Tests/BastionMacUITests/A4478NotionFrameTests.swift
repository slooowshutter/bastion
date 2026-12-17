import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4478_productionFrameSpansTheExpandedNotionColumnAfterRenderingClassic() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    let original = Theme.style
    defer {
        Theme.style = original
        _ = app.perform(set, with: NSNumber(value: before), with: key)
    }

    for theme in ["graphite", "notion"] {
        Theme.style = StyleTokens.of(theme)
        for width in [520, 1280] {
            let calls = DataRequests()
            let model = calls.model
            let production = DataSample.production.connectionID
            if width == 520 {
                model.connections[2].sources.removeAll()
            } else {
                model.schemas[production] = BNDataSchema.with { $0.server = String(repeating: "Database server ", count: 24) }
            }
            model.failures[production] = "The database did not respond."
            let appearance = AppearanceSettings(defaults: MemoryDefaults())
            let root = NSHostingView(rootView: DataHomeView(model: model, appearance: appearance)
                .buttonStyle(.plain).background(DataLook.work))
            let size = NSSize(width: width, height: 900)
            let window = host(root, size: size)
            defer { window.close() }
            _ = try Snapshotter.png(of: root, size: size)

            @MainActor func node(_ id: String) -> AnyObject? {
                root.layoutSubtreeIfNeeded()
                var stack: [AnyObject] = [root]
                var seen = Set<ObjectIdentifier>()
                while let item = stack.popLast() {
                    guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                    if item.accessibilityIdentifier?() == id { return item }
                    stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
                }
                return nil
            }

            @MainActor func press(_ id: String) async throws {
                try await a923Until(id) { node(id) != nil }
                try #require(node(id)?.accessibilityPerformPress?() == true)
            }

            @MainActor func checkFrame(_ expected: Bool) throws {
                root.layoutSubtreeIfNeeded()
                let bitmap = try #require(NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: Int(size.height), bitsPerSample: 8,
                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                bitmap.size = size
                root.cacheDisplay(in: root.bounds, to: bitmap)
                let column = NotionPage<EmptyView>.column(width: size.width)
                let left = ((size.width - column) / 2).rounded()
                let edges = [Int(left), Int(left + column) - 1]
                let red = NSColor(DataLook.red)
                let counts = edges.map { x in
                    (0..<bitmap.pixelsHigh).count { close(bitmap.colorAt(x: x, y: $0), red) }
                }
                if counts.contains(where: { ($0 > 0) != expected }) {
                    let frame = node("data.production")?.accessibilityFrame?()
                    let png = try #require(bitmap.representation(using: .png, properties: [:]))
                    Attachment.record(png, named: "a4478-\(theme)-\(width)-\(expected).png")
                    Issue.record("Expected production \(expected) at \(edges), found \(counts) red pixels. Frame \(String(describing: frame)), bounds \(root.bounds)")
                }
            }

            appearance.layout = .notion
            try await press("data.group.0")
            try await a923Until("production group hidden") { node("data.connection.row.2") == nil }
            try checkFrame(false)
            try await press("data.failure.2")
            try await a923Until("production retry") { model.selectedID == production && node("data.open") != nil }
            try checkFrame(true)
            try await press("data.connection.row.0")
            try await a923Until("local disclosure") { model.selected == DataSample.local && node("data.open") != nil }
            try checkFrame(false)
            #expect(!window.isVisible && !window.isKeyWindow && calls.bodies.isEmpty)
        }
    }
}
