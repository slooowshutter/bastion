#if os(macOS)
import AppKit
import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// Card A3011: the pictures of Chief's screens on the phone, each at the
// standard text size and at the largest that the app follows. They go to
// `shots/` of the card's folder (beside `apple/`), where the lead takes
// them, and each one is checked: the size of the phone, not blank, in the
// theme, nothing at the edges.

/// The folder of the card: three levels above `apple/PhoneApp/Tests/BastionPhoneUITests`.
private let a3011_shots: URL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("shots")

/// The two sizes of every picture.
private let a3011_sizes: [(name: String, size: DynamicTypeSize)] = [("default", .large), ("largest", PhoneTheme.largestTextSize)]

@MainActor private func a3011_keep(_ png: Data, _ name: String) throws -> NSBitmapImageRep {
    try FileManager.default.createDirectory(at: a3011_shots, withIntermediateDirectories: true)
    try png.write(to: a3011_shots.appendingPathComponent(name + ".png"))
    let bitmap = try #require(NSBitmapImageRep(data: png))
    #expect(bitmap.pixelsWide == 1206 && bitmap.pixelsHigh == 2622, "\(name)")
    expectThemePicture(bitmap, name, colors: 30)
    a3011_expectEdgesDark(bitmap, name)
    return bitmap
}

/// Nothing runs past the edge of the screen: the strips at its two sides
/// stay as dark as the theme's fills.
@MainActor private func a3011_expectEdgesDark(_ bitmap: NSBitmapImageRep, _ what: String) {
    let strip = 3 * Int(PhoneSnapshot.scale)
    let fill = drawnColor(PhoneTheme.Color.hover)
    let most = max(fill.r, fill.g, fill.b) + 8
    for side in [0..<strip, (bitmap.pixelsWide - strip)..<bitmap.pixelsWide] {
        var lit = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
            for x in side {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if Int(c.redComponent * 255) > most || Int(c.greenComponent * 255) > most || Int(c.blueComponent * 255) > most { lit += 1 }
            }
        }
        #expect(lit == 0, "\(what): \(lit) lit pixels at the edge")
    }
}

/// Each `PhoneScreen` of Chief that this card draws, at both sizes.
@MainActor @Test func a3011_shotsOfEachScreenOfChief() throws {
    let screens: [PhoneScreen] = [.chief, .chiefEmpty, .chiefThread, .chiefDrafts, .chiefLevel, .workspaces]
    for screen in screens {
        var lit: [Int] = []
        for (name, size) in a3011_sizes {
            let bitmap = try a3011_keep(try PhoneSnapshot.png(of: screen, dynamicTypeSize: size), "\(screen.rawValue)-\(name)")
            lit.append(bitmap.representation(using: .png, properties: [:])?.count ?? 0)
        }
        #expect(lit[0] != lit[1], "\(screen) did not change with the text size")
    }
}

/// The states that no `PhoneScreen` shows: one thread, the strip with every
/// row, a draft being edited, and one prompt of each author.
@MainActor @Test func a3011_shotsOfTheOtherStates() throws {
    for (name, size) in a3011_sizes {
        _ = try a3011_keep(
            try PhoneSnapshot.png(drawing: ChiefTabScreen(values: PhoneChiefSample.oneThreadTab).phoneTabBar(.chief), dynamicTypeSize: size),
            "chief-one-thread-\(name)")
        _ = try a3011_keep(
            try PhoneSnapshot.png(
                drawing: ChiefThreadScreen(values: PhoneChiefSample.fullStripChat, stripNow: { PhoneChiefSample.now }), dynamicTypeSize: size),
            "chief-thread-full-strip-\(name)")
        _ = try a3011_keep(
            try PhoneSnapshot.png(
                drawing: ChatScreen(
                    values: PhoneChiefSample.draftsChat, actions: .none, stripNow: { PhoneChiefSample.now }, editing: PhoneChiefSample.draftRow),
                dynamicTypeSize: size),
            "chief-draft-editing-\(name)")
        _ = try a3011_keep(
            try PhoneSnapshot.png(drawing: ChatScreen(values: PhoneChiefSample.steeredChat, actions: .none), dynamicTypeSize: size),
            "chief-level-chip-\(name)")
        // Six authors are more than one screen: three and three.
        for (part, blocks) in [("1", Array(PhoneChiefSample.authors.prefix(3))), ("2", Array(PhoneChiefSample.authors.suffix(3)))] {
            var authors = PhoneChiefSample.threadChat
            authors.blocks = blocks
            authors.strip = []
            _ = try a3011_keep(
                try PhoneSnapshot.png(drawing: ChiefThreadScreen(values: authors), dynamicTypeSize: size), "chief-authors-\(part)-\(name)")
        }
    }
}
#endif
