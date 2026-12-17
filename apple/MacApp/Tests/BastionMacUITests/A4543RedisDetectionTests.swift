import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4543Picker(_ view: NSView) -> NSPopUpButton? {
    if let picker = view as? NSPopUpButton, picker.itemTitles.contains("Hex") { return picker }
    for child in view.subviews {
        if let picker = a4543Picker(child) { return picker }
    }
    return nil
}

@MainActor private struct A4543Preview {
    let view: NSView

    func choose(_ title: String) throws {
        let menu = try #require(a4543Picker(view)?.menu)
        let index = try #require(menu.items.firstIndex { $0.title == title })
        menu.performActionForItem(at: index)
    }

    func node(_ suffix: String) -> AnyObject? {
        view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [view]
        var seen = Set<ObjectIdentifier>()
        while let item = pending.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "data.redis." + suffix { return item }
            pending += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func value(_ suffix: String) -> String? {
        guard let item = node(suffix) else { return nil }
        let read: (() -> Any?)? = item.accessibilityValue
        return read?() as? String ?? item.accessibilityLabel?()
    }
}

@MainActor private func a4543Inspect(
    _ bytes: Data, cut: Bool = false, browser: RedisBrowserModel? = nil,
    _ check: @MainActor (A4543Preview) async throws -> Void
) async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: previous), with: key) }

    var detail = browser?.detail ?? BNRedisKey()
    detail.kind = "string"
    detail.ttlMs = -1
    detail.value = bytes
    detail.cut = cut
    let view = NSHostingView(rootView: RedisKeyDetail(key: detail, readAt: Date(), browser: browser))
    let window = host(view, size: NSSize(width: 298, height: 640))
    defer { window.close() }
    let preview = A4543Preview(view: view)
    try await a923Until("a local string preview") { preview.node("mode") != nil && a4543Picker(view) != nil }
    #expect(preview.node("detected") == nil)
    try await check(preview)
}

@MainActor @Test func a4543_detectionResetsSectionsAndKeepsOriginalJSONTokensWithoutReadingAgain() async throws {
    let fixture = A3997Fixture(kind: "string")
    try await fixture.visit { model, _ in
        let before = await fixture.wire.commands.count
        let raw = #"{"n":[9007199254740993123456789],"n":1.2300e+009,"pad":""# + String(repeating: "x", count: Limits.dataCellMaxBytes) + #""}"#
        try await a4543Inspect(Data(raw.utf8), browser: model) { scene in
            #expect(a4543Picker(scene.view)?.title == "Text")
            #expect(scene.value("content") == RedisStringPreview.section(raw, at: 0))
            try #require(scene.node("more")?.accessibilityPerformPress?() == true)
            try await a923Until("the end of the original text") { scene.value("content") == RedisStringPreview.section(raw, at: 1) }
            try scene.choose("Detected")
            try await a923Until("the first formatted section") { scene.value("detected") == "Showing JSON" }
            #expect(scene.value("content")?.hasPrefix("{\n  \"n\": [\n    9007199254740993123456789\n  ],\n  \"n\": 1.2300e+009,") == true)
            try scene.choose("Text")
            try await a923Until("original bytes restored") {
                scene.node("detected") == nil && scene.value("content") == RedisStringPreview.section(raw, at: 0)
            }
        }
        #expect(await fixture.wire.commands.count == before)
    }
}

@MainActor @Test func a4543_detectionRespectsCutInvalidUTF8AndIncompleteSyntax() async throws {
    let number = "-18446744073709551616123.00001230e+20"
    for (value, cut, expected) in [(number, false, "Number"), (number, true, "Text"),
                                   ("[1]", true, "Text"), ("[1,]", false, "Text"), ("{}{}", false, "Text")] {
        try await a4543Inspect(Data(value.utf8), cut: cut) { scene in
            try scene.choose("Detected")
            try await a923Until("the resolved format") { scene.value("detected") == "Showing " + expected }
            #expect(scene.value("content") == value)
            if cut {
                #expect(scene.value("size")?.contains("Partial") == true)
                try scene.choose("JSON")
                try await a923Until("partial JSON unavailable") { scene.node("detected") == nil && scene.node("content") == nil }
            }
        }
    }
    try await a4543Inspect(Data([0x41, 0xf0, 0x9f]), cut: true) { scene in
        try scene.choose("Detected")
        try await a923Until("hex for a split scalar") { scene.value("detected") == "Showing Hex" && scene.node("hex.0") != nil }
        #expect(scene.node("content") == nil)
    }
}

@MainActor @Test func a4543_sqlCellsAndCollectionsKeepTheExistingChoices() async throws {
    let raw = "[1]"
    let cell = BNDataCell.with { $0.text = raw; $0.bytes = UInt64(raw.utf8.count) }
    let entry = RedisStringInspector(preview: RedisStringPreview(bytes: Data(raw.utf8)), detectJSON: true, prefix: "data.redis.entries.value.0")
    for inspector in [AnyView(DataJSONCell(cell: cell)), AnyView(entry)] {
        let view = NSHostingView(rootView: inspector)
        let window = host(view, size: NSSize(width: 310, height: 400))
        defer { window.close() }
        try await a923Until("the original JSON picker") {
            view.layoutSubtreeIfNeeded()
            return a4543Picker(view)?.title == "JSON"
        }
        #expect(a4543Picker(view)?.itemTitles == ["Text", "JSON", "Hex", "Number"])
    }
}
