import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4267_compactPanelsFollowTheDisplayedConnectionWithoutReads() throws {
    let calls = DataRequests()
    let model = calls.model
    DataSample.show("production", on: model)
    let tables = DataBrowserPopover(model: model, presented: .constant(true), panel: .tables(.constant(false)))
    let cell = DataBrowserPopover(model: model, presented: .constant(true), panel: .cell)

    @MainActor func check(_ production: Bool) throws {
        for (panel, width) in [(tables, Int(DataLook.sidebar)), (cell, 300)] {
            let view = NSHostingView(rootView: panel)
            let size = NSSize(width: width, height: 440)
            let window = host(view, size: size)
            defer { window.close() }
            #expect(view.fittingSize == size && !window.isVisible)
            // Measure in the same color space as the connection settings frame.
            let bitmap = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: Int(size.height), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = size
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let edge = bitmap.colorAt(x: width - 1, y: bitmap.pixelsHigh / 2)
            #expect(close(edge, NSColor(DataLook.red)) == production)
        }
    }

    try check(true)
    var replacement = DataSample.production
    replacement.tag = .local
    model.connections = [replacement]
    try check(false)
    model.connections = [DataSample.production]
    try check(true)
    model.connections = [DataSample.local]
    try check(false)

    DataSample.show("cell", on: model)
    try check(false)
    DataSample.show("production", on: model)
    model.home()
    try check(false)
    #expect(calls.bodies.isEmpty)
}
