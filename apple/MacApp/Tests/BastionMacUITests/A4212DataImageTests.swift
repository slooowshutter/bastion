import AppKit
import BastionKit
import ImageIO
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4212Image(_ type: String = "png", width: Int = 32, height: Int = 18) throws -> Data {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(srgbRed: 0.3, green: 0.4, blue: 0.7, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, "public.\(type)" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
}

private func a4212Key(_ value: Data) -> BNRedisKey {
    .with { $0.request.key = Data("avatar:12".utf8); $0.kind = "string"; $0.value = value; $0.ttlMs = -1 }
}

private func a4212Cell(_ text: String) -> BNDataCell {
    .with { $0.text = text; $0.bytes = UInt64(text.utf8.count) }
}

@Test func a4212_completePNGAndJPEGUseOnlyTheSelectedValue() throws {
    let column = BNDataResultColumn.with { $0.name = "avatar"; $0.type = "text" }
    for type in ["png", "jpeg"] {
        let bytes = try a4212Image(type)
        let encoded = bytes.base64EncodedString()
        let raw = DataImage.Source.redis(a4212Key(bytes))
        try #require(raw.candidate)
        let picture = try #require(raw.decode())
        #expect(!picture.base64 && picture.format == type.uppercased())
        #expect(picture.picture.image.width == 32 && picture.picture.image.height == 18)
        for text in [encoded, "data:image/\(type);base64," + encoded] {
            let cell = a4212Cell(text)
            for source in [DataImage.Source.cell(cell, column), .redis(a4212Key(Data(text.utf8)))] {
                #expect(source.candidate)
                let decoded = try #require(source.decode())
                #expect(decoded.base64 && decoded.format == type.uppercased())
            }
            #expect(cell.text.utf8.elementsEqual(text.utf8))
        }
        let wrong = type == "png" ? "jpeg" : "png"
        for text in ["data:image/\(wrong);base64," + encoded, encoded + "=", "\n" + encoded,
                     "data:image/\(type)," + encoded, encoded + "\n", "avatars/12.png", "<svg/>"] {
            #expect(DataImage.Source.cell(a4212Cell(text), column).decode() == nil)
        }
        #expect(DataImage.Source.redis(a4212Key(Data(bytes.dropLast()))).decode() == nil)
    }
}

@Test func a4212_rejectsCutMalformedPrivateUnknownAndOversizedData() throws {
    let bytes = try a4212Image()
    let edge = Limits.ideaPhotoMaxEdge + 1
    let bad = [try a4212Image("tiff"), try a4212Image(width: edge), try a4212Image(height: edge),
               Data(bytes.prefix(8) + bytes.suffix(12)), bytes + Data([0]), Data(repeating: 0, count: Limits.dataCellFullMaxBytes + 1)]
    for value in bad {
        #expect(DataImage.Source.redis(a4212Key(value)).decode() == nil)
    }
    var key = a4212Key(bytes)
    key.cut = true
    #expect(DataImage.Source.redis(key).decode() == nil)
    key.cut = false
    key.kind = "ReJSON-RL"
    #expect(DataImage.Source.redis(key).decode() == nil)
    key.kind = "string"
    key.request.key = Data("session:12".utf8)
    #expect(DataImage.Source.redis(key).decode() == nil)
    let column = BNDataResultColumn.with { $0.name = "photo" }
    var cell = a4212Cell(bytes.base64EncodedString())
    #expect(DataImage.Source.cell(cell, .with { $0.name = "access_token" }).decode() == nil)
    cell.cut = true
    #expect(DataImage.Source.cell(cell, column).decode() == nil)
    cell.cut = false
    cell.isNull = true
    #expect(DataImage.Source.cell(cell, column).decode() == nil)
    cell.isNull = false
    cell.bytes += 1
    #expect(DataImage.Source.cell(cell, column).decode() == nil)

    let large = a4212Cell(try a4212Image("jpeg", width: 1024, height: 768).base64EncodedString())
    try #require(large.bytes > Limits.dataCellMaxBytes && large.bytes < Limits.dataCellFullMaxBytes)
    #expect(DataImage.Source.cell(large, column).decode() == nil)
    #expect(DataImage.Source.cell(large, column, expanded: true).decode() != nil)
}

@MainActor @Test func a4212_previewIsExplicitResetsWithSelectionAndLeavesSourceAndReadCountAlone() async throws {
    let spy = DataRequests()
    try await spy.opened()
    let model = spy.model
    var rows = try #require(model.rows)
    let column = try #require(rows.columns.firstIndex { $0.name == "avatar_url" })
    let original = a4212Cell(try a4212Image().base64EncodedString())
    rows.rows[0].cells[column] = original
    rows.rows[1].cells[column] = original
    model.rows = rows
    model.selectCell(row: 0, column: column)
    spy.bodies.removeAll()

    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }
    let root = NSHostingView(rootView: AnyView(DataCellInspector(model: model)))
    let window = host(root, size: NSSize(width: 300, height: 640))
    defer { window.close() }

    @MainActor func node(_ word: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [root]
        var seen = Set<ObjectIdentifier>()
        while let item = stack.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == "data.image." + word { return item }
            stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    try await a923Until("a preview action on the selected cell") { node("open") != nil }
    #expect(node("size") == nil)
    try #require(node("open")?.accessibilityPerformPress?() == true)
    try await a923Until("the in-memory image size") { node("size") != nil && node("close") != nil }
    #expect(model.cell == original && model.rows == rows)
    model.selectCell(row: 1, column: column)
    try await a923Until("a fresh selection despite identical bytes") { node("open") != nil && node("size") == nil }
    try #require(node("open")?.accessibilityPerformPress?() == true)
    model.page = .structure
    try await a923Until("the old pane no longer owns a preview") { node("open") == nil && node("close") == nil }

    let instant = Date(timeIntervalSince1970: 0)
    var key = a4212Key(try a4212Image())
    root.rootView = AnyView(RedisKeyDetail(key: key, readAt: instant))
    try await a923Until("the Redis string action") { node("open") != nil }
    try #require(node("open")?.accessibilityPerformPress?() == true)
    try await a923Until("the checked Redis image") { node("size") != nil }
    key.value = try a4212Image("jpeg")
    root.rootView = AnyView(RedisKeyDetail(key: key, readAt: instant))
    try await a923Until("new bytes require another click") { node("open") != nil && node("size") == nil }
    try #require(node("open")?.accessibilityPerformPress?() == true)
    key.request.target.sourceID = "another"
    root.rootView = AnyView(RedisKeyDetail(key: key, readAt: instant))
    try await a923Until("another source does not inherit the pending image") { node("open") != nil && node("close") == nil }
    #expect(node("size") == nil && spy.bodies.isEmpty && !window.isVisible)
}
