#if os(macOS)
import AppKit
import Testing
@testable import PitwallPhoneUI

/// Each screen draws at the size of an iPhone 17 Pro, and not as one flat
/// color: a view that drew nothing into its picture passed for done before.
@MainActor @Test func a701_everyScreenDrawsAtThePhoneSize() throws {
    for screen in PhoneScreen.allCases {
        let png = try PhoneSnapshot.png(of: screen)
        let bitmap = try #require(NSBitmapImageRep(data: png))
        #expect(bitmap.pixelsWide == 1206, "\(screen)")
        #expect(bitmap.pixelsHigh == 2622, "\(screen)")
        var colors = Set<String>()
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 9) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 9) {
                guard let c = bitmap.colorAt(x: x, y: y) else { continue }
                colors.insert("\(Int(c.redComponent * 255)),\(Int(c.greenComponent * 255)),\(Int(c.blueComponent * 255))")
            }
        }
        #expect(colors.count > 40, "\(screen) drew \(colors.count) colors")
    }
}

/// The corners are the black of design 15, on every screen.
@MainActor @Test func a701_theBackgroundIsBlack() throws {
    for screen in PhoneScreen.allCases {
        let bitmap = try #require(NSBitmapImageRep(data: try PhoneSnapshot.png(of: screen)))
        let corner = try #require(bitmap.colorAt(x: 2, y: 2))
        #expect(corner.redComponent < 0.02 && corner.greenComponent < 0.02 && corner.blueComponent < 0.02, "\(screen)")
    }
}
#endif
