#if os(macOS)
import AppKit
import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// Card A3012: the pictures of Chief's items on "Needs you" and of the plan
// (proposed, running, running and waiting for the yes to a change), each at
// the standard and at the largest text size: the screen as the phone shows
// it, and the whole of it as one tall picture. They go to the folder of
// `A3012_SHOTS`, else /tmp/a3012-shots. Each one is checked: drawn, the
// size of the phone, and not the same at the two text sizes.

private let a3012Folder = URL(
    fileURLWithPath: ProcessInfo.processInfo.environment["A3012_SHOTS"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp/a3012-shots")

private let a3012Sizes: [(name: String, size: DynamicTypeSize)] = [("default", .large), ("largest", PhoneTheme.largestTextSize)]

/// `screen` at the size of the phone, and as tall as `tall` points.
@MainActor
private func a3012Shots<Screen: View>(_ name: String, tall: [CGFloat], _ screen: @MainActor () -> Screen) throws {
    try FileManager.default.createDirectory(at: a3012Folder, withIntermediateDirectories: true)
    var drawn: [Data] = []
    for (index, size) in a3012Sizes.enumerated() {
        let png = try PhoneSnapshot.png(drawing: screen(), dynamicTypeSize: size.size)
        let bitmap = try #require(NSBitmapImageRep(data: png))
        #expect(bitmap.pixelsWide == 1206 && bitmap.pixelsHigh == 2622, "\(name)")
        try png.write(to: a3012Folder.appendingPathComponent("a3012-\(name)-\(size.name).png"))
        drawn.append(png)
        let whole = try a3012Tall(screen(), height: tall[index], size: size.size)
        try whole.write(to: a3012Folder.appendingPathComponent("a3012-\(name)-\(size.name)-whole.png"))
    }
    #expect(drawn[0] != drawn[1], "\(name): the text size changes the picture")
}

/// A screen drawn `height` points tall, so the whole of its list shows.
@MainActor
private func a3012Tall<Screen: View>(_ screen: Screen, height: CGFloat, size: DynamicTypeSize) throws -> Data {
    let content = screen
        .safeAreaPadding(.top, PhoneSnapshot.safeTop)
        .safeAreaPadding(.bottom, PhoneSnapshot.safeBottom)
        .environment(\.phoneStillPicture, true)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...PhoneTheme.largestTextSize)
        .environment(\.dynamicTypeSize, size)
    let hosting = NSHostingView(rootView: content)
    let frame = NSRect(x: 0, y: 0, width: PhoneSnapshot.points.width, height: height)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = hosting
    hosting.frame = frame
    defer { withExtendedLifetime(window) {} }
    for _ in 0..<6 {
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
    }
    let scale = PhoneSnapshot.scale
    let bitmap = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(frame.width * scale), pixelsHigh: Int(frame.height * scale), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    bitmap.size = frame.size
    hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
    return try #require(bitmap.representation(using: .png, properties: [:]))
}

/// The actions as the root wires them: the workspace of an item opens from it.
private let a3012Opens = NeedsYouActions(openChat: { _ in }, openSetup: { _ in }, answer: { _, _, _ in }, openWorkspace: { _, _ in })

@MainActor
@Test func a3012_shotsOfChiefsItemsOnNeedsYou() throws {
    let values = NeedsYouChiefSample.values()
    try a3012Shots("needs-you", tall: [1480, 2330]) {
        NeedsYouScreen(values: values, actions: a3012Opens).phoneTabBar(.needsYou, needsYou: values.count)
    }
    // An answer on its way: the question says "Sending…", and every button of its card is off.
    var answers = NeedsYouAnswerState()
    let question = try #require(values.chief.first)
    answers.chiefSending[question.key] = NeedsYouChiefSent(chief: question, choiceID: "eur")
    let sending = NeedsYouChiefSample.values(answers: answers)
    try a3012Shots("needs-you-sending", tall: [1480, 2330]) {
        NeedsYouScreen(values: sending, actions: a3012Opens).phoneTabBar(.needsYou, needsYou: sending.count)
    }
}

@MainActor
@Test func a3012_shotsOfThePlan() throws {
    // As the root wires it: a lane's workspace opens from it.
    let actions = PlanActions(openWorkspace: { _ in })
    try a3012Shots("plan-proposed", tall: [1310, 1950]) { PlanScreen(values: PlanSample.proposed, actions: actions) }
    try a3012Shots("plan-running", tall: [1880, 2620]) { PlanScreen(values: PlanSample.running, actions: actions) }
    try a3012Shots("plan-changed", tall: [1330, 1820]) { PlanScreen(values: PlanSample.changed, actions: actions) }
}
#endif
