import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Card A1501. The photos of the sample ideas, drawn in code, so that the
// pictures and the fixture host (`--fixture`) show every new screen with no
// engine and no file: a screenshot of a league table in a gym app, a photo
// of a whiteboard, and a chart of attendance.

enum IdeaSampleImages {
    /// A screenshot of a gym app in dark mode: this week's league.
    static let league: CGImage? = draw(width: 393, height: 852, scale: 2, drawLeague)
    /// A whiteboard with the plan of the league on the gym's TV.
    static let whiteboard: CGImage? = draw(width: 800, height: 600, scale: 2, drawWhiteboard)
    /// A chart of the attendance of the classes, before and after the pilot.
    static let chart: CGImage? = draw(width: 600, height: 450, scale: 2, drawChart)

    /// The JPEG of `image`, as the phone would send it.
    static func jpeg(_ image: CGImage?) -> Data? {
        guard let image else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    // MARK: Drawing

    /// A canvas of `width` by `height` points at `scale`, its origin at the
    /// top left, as a screen counts.
    private struct Canvas {
        let context: CGContext

        func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
            CGColor(
                srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255,
                alpha: alpha)
        }

        func fill(_ rect: CGRect, _ hex: UInt32, _ alpha: CGFloat = 1, radius: CGFloat = 0) {
            context.setFillColor(color(hex, alpha))
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        }

        func stroke(_ rect: CGRect, _ hex: UInt32, width: CGFloat, radius: CGFloat = 0, alpha: CGFloat = 1) {
            context.setStrokeColor(color(hex, alpha))
            context.setLineWidth(width)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.strokePath()
        }

        func circle(_ center: CGPoint, _ radius: CGFloat, _ hex: UInt32, _ alpha: CGFloat = 1) {
            context.setFillColor(color(hex, alpha))
            context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }

        func line(_ points: [CGPoint], _ hex: UInt32, width: CGFloat, alpha: CGFloat = 1, dash: [CGFloat] = []) {
            guard let first = points.first else { return }
            context.setStrokeColor(color(hex, alpha))
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setLineDash(phase: 0, lengths: dash)
            context.move(to: first)
            for point in points.dropFirst() { context.addLine(to: point) }
            context.strokePath()
            context.setLineDash(phase: 0, lengths: [])
        }

        /// One line of text with its baseline at `y`; `align` 0 is left, 1
        /// right, 0.5 centred on `x`. Returns its width.
        @discardableResult
        func text(_ string: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool = false, _ hex: UInt32, alpha: CGFloat = 1, align: CGFloat = 0)
            -> CGFloat
        {
            let base = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
            let font: CTFont = base ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color(hex, alpha)]
            guard let attributed = CFAttributedStringCreate(nil, string as CFString, attributes as CFDictionary) else { return 0 }
            let line = CTLineCreateWithAttributedString(attributed)
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            context.saveGState()
            // The canvas counts down from the top: the text is turned back up.
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = CGPoint(x: x - width * align, y: y)
            CTLineDraw(line, context)
            context.restoreGState()
            return width
        }
    }

    private static func draw(width: Int, height: Int, scale: Int, _ body: (Canvas, CGSize) -> Void) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width * scale, height: height * scale, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height * scale))
        context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        context.setAllowsAntialiasing(true)
        context.setShouldSmoothFonts(true)
        body(Canvas(context: context), CGSize(width: width, height: height))
        return context.makeImage()
    }

    // MARK: The league (a screenshot, 393 by 852)

    private static func drawLeague(_ c: Canvas, _ size: CGSize) {
        let white: UInt32 = 0xf5f5f7
        let grey: UInt32 = 0x8e8e93
        let gold: UInt32 = 0xf5c542
        c.fill(CGRect(origin: .zero, size: size), 0x000000)
        // The status bar.
        c.text("9:41", x: 52, y: 38, size: 17, bold: true, white, align: 0.5)
        for bar in 0..<4 {
            let height = CGFloat(4 + bar * 2)
            c.fill(CGRect(x: 297 + CGFloat(bar) * 5, y: 36 - height, width: 3, height: height), white, radius: 1)
        }
        c.stroke(CGRect(x: 330, y: 25, width: 25, height: 12), white, width: 1, radius: 3.5, alpha: 0.4)
        c.fill(CGRect(x: 332, y: 27, width: 18, height: 8), white, radius: 2)
        c.fill(CGRect(x: 356.5, y: 29, width: 1.5, height: 4), white, 0.4, radius: 0.75)

        // The head.
        c.fill(CGRect(x: 20, y: 76, width: 34, height: 34), gold, radius: 10)
        c.text("♛", x: 37, y: 100, size: 19, bold: true, 0x1a1400, align: 0.5)
        c.text("Gold League", x: 64, y: 92, size: 22, bold: true, white)
        c.text("Week 47 · resets Monday 06:00", x: 64, y: 110, size: 13, grey)
        c.text("2d 13h", x: 373, y: 100, size: 15, bold: true, gold, align: 1)

        // The switch.
        c.fill(CGRect(x: 20, y: 130, width: 353, height: 34), 0x1c1c1e, radius: 10)
        c.fill(CGRect(x: 23, y: 133, width: 115, height: 28), 0x3a3a3c, radius: 8)
        c.text("This week", x: 80.5, y: 152, size: 13.5, bold: true, white, align: 0.5)
        c.text("Last week", x: 196.5, y: 152, size: 13.5, grey, align: 0.5)
        c.text("All gyms", x: 314.5, y: 152, size: 13.5, grey, align: 0.5)

        let people: [(name: String, gym: String, xp: String, hue: UInt32)] = [
            ("Léa Martin", "Basic-Fit Lyon 3", "1 480", 0xf97316),
            ("Karim Benali", "Basic-Fit Lyon 7", "1 395", 0x38bdf8),
            ("Sofia Rossi", "Basic-Fit Lyon 3", "1 210", 0xa78bfa),
            ("You", "Basic-Fit Lyon 3", "1 180", 0x4ade80),
            ("Tom Durand", "Basic-Fit Villeurbanne", "990", 0xf472b6),
            ("Inès Laurent", "Basic-Fit Lyon 7", "870", 0xfacc15),
            ("Hugo Petit", "Basic-Fit Lyon 3", "640", 0x60a5fa),
            ("Nora Klein", "Basic-Fit Villeurbanne", "410", 0xfb7185),
        ]
        var y: CGFloat = 192
        c.text("▲  PROMOTION ZONE", x: 20, y: y, size: 11.5, bold: true, 0x4ade80)
        y += 12
        for (index, person) in people.enumerated() {
            if index == 2 {
                c.line([CGPoint(x: 20, y: y + 6), CGPoint(x: 373, y: y + 6)], 0x4ade80, width: 1, alpha: 0.35, dash: [4, 4])
                y += 14
            }
            if index == 6 {
                c.line([CGPoint(x: 20, y: y + 6), CGPoint(x: 373, y: y + 6)], 0xf87171, width: 1, alpha: 0.35, dash: [4, 4])
                c.text("▼  RELEGATION ZONE", x: 20, y: y + 26, size: 11.5, bold: true, 0xf87171)
                y += 36
            }
            let you = person.name == "You"
            if you {
                c.fill(CGRect(x: 12, y: y, width: 369, height: 58), 0x16261c, radius: 14)
                c.stroke(CGRect(x: 12.5, y: y + 0.5, width: 368, height: 57), 0x4ade80, width: 1, radius: 14, alpha: 0.55)
            }
            let rankColor: UInt32 = index < 2 ? 0x4ade80 : index >= 6 ? 0xf87171 : grey
            c.text("\(index + 1)", x: 33, y: y + 35, size: 16, bold: true, rankColor, align: 0.5)
            c.circle(CGPoint(x: 72, y: y + 29), 19, person.hue, 0.22)
            let initials = person.name.split(separator: " ").compactMap(\.first).map(String.init).joined()
            c.text(you ? "Me" : initials, x: 72, y: y + 34.5, size: 14, bold: true, person.hue, align: 0.5)
            c.text(person.name, x: 102, y: y + 26, size: 16, bold: true, white)
            c.text(person.gym, x: 102, y: y + 45, size: 13, grey)
            c.text("\(person.xp) XP", x: 369, y: y + 35, size: 15, bold: true, you ? 0x4ade80 : white, align: 1)
            y += 62
        }

        // The tab bar.
        c.fill(CGRect(x: 0, y: 768, width: size.width, height: 84), 0x0c0c0d)
        c.line([CGPoint(x: 0, y: 768.5), CGPoint(x: size.width, y: 768.5)], white, width: 1, alpha: 0.1)
        let tabs = ["Train", "League", "Gyms", "Me"]
        for (index, tab) in tabs.enumerated() {
            let x = size.width / 8 * CGFloat(index * 2 + 1)
            let on = index == 1
            if index == 1 {
                c.fill(CGRect(x: x - 11, y: 782, width: 22, height: 17), on ? gold : grey, radius: 4)
            } else {
                c.stroke(CGRect(x: x - 10, y: 782, width: 20, height: 17), grey, width: 1.6, radius: index == 3 ? 8.5 : 4)
            }
            c.text(tab, x: x, y: 815, size: 10.5, bold: on, on ? white : grey, align: 0.5)
        }
        c.fill(CGRect(x: size.width / 2 - 67, y: 838, width: 134, height: 5), white, radius: 2.5)
    }

    // MARK: The whiteboard (a photo, 800 by 600)

    private static func drawWhiteboard(_ c: Canvas, _ size: CGSize) {
        let context = c.context
        // The board, lit from the top left.
        if let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: [c.color(0xf1f2ee), c.color(0xdcded8), c.color(0xc9ccc5)] as CFArray, locations: [0, 0.6, 1])
        {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
        }
        // A trace of an old drawing that was wiped.
        c.line([CGPoint(x: 560, y: 470), CGPoint(x: 700, y: 430), CGPoint(x: 760, y: 500)], 0x8a8f99, width: 10, alpha: 0.08)
        c.fill(CGRect(x: 0, y: 0, width: size.width, height: 14), 0xa7aaa6)
        c.fill(CGRect(x: 0, y: 14, width: size.width, height: 3), 0x7d807c, 0.6)

        context.saveGState()
        context.translateBy(x: 400, y: 300)
        context.rotate(by: -0.02)
        context.translateBy(x: -400, y: -300)
        let blue: UInt32 = 0x1f4fa0
        let ink: UInt32 = 0x23262b
        let red: UInt32 = 0xc0392b

        // The TV by the front desk, with the league on it.
        c.stroke(CGRect(x: 70, y: 92, width: 380, height: 236), ink, width: 5, radius: 10)
        c.line([CGPoint(x: 230, y: 330), CGPoint(x: 214, y: 372)], ink, width: 5)
        c.line([CGPoint(x: 290, y: 330), CGPoint(x: 306, y: 372)], ink, width: 5)
        c.line([CGPoint(x: 190, y: 374), CGPoint(x: 330, y: 374)], ink, width: 5)
        c.text("GOLD LEAGUE · WEEK 47", x: 92, y: 132, size: 24, bold: true, blue)
        c.line([CGPoint(x: 92, y: 144), CGPoint(x: 420, y: 140)], blue, width: 3)
        let rows = [("1", "Léa", "1480"), ("2", "Karim", "1395"), ("3", "Sofia", "1210"), ("4", "Ana", "1180"), ("5", "Tom", "990")]
        for (index, row) in rows.enumerated() {
            let y = 178 + CGFloat(index) * 30
            c.text(row.0, x: 96, y: y, size: 21, bold: true, index < 2 ? 0x1e8449 : ink)
            c.text(row.1, x: 130, y: y, size: 21, ink)
            c.text(row.2, x: 420, y: y, size: 21, bold: true, ink, align: 1)
        }
        c.stroke(CGRect(x: 84, y: 154, width: 352, height: 56), 0x1e8449, width: 3, radius: 8)

        // What goes with it.
        c.text("Mon 06:00 → reset", x: 492, y: 128, size: 26, bold: true, ink)
        c.text("top 2 ↑   bottom 2 ↓", x: 492, y: 176, size: 24, ink)
        c.text("by level, 8 per league", x: 492, y: 220, size: 22, blue)
        c.line([CGPoint(x: 456, y: 210), CGPoint(x: 482, y: 200)], ink, width: 4)
        // A QR code to join, under the table.
        c.text("QR = join", x: 560, y: 300, size: 24, bold: true, red)
        c.stroke(CGRect(x: 492, y: 276, width: 56, height: 56), ink, width: 4, radius: 3)
        let cells: [(Int, Int)] = [(0, 0), (2, 0), (1, 1), (3, 1), (0, 2), (2, 2), (3, 3), (1, 3)]
        for (column, row) in cells {
            c.fill(CGRect(x: 499 + CGFloat(column) * 11, y: 283 + CGFloat(row) * 11, width: 9, height: 9), ink)
        }
        c.line([CGPoint(x: 470, y: 300), CGPoint(x: 448, y: 300)], red, width: 4)
        c.line([CGPoint(x: 456, y: 292), CGPoint(x: 448, y: 300), CGPoint(x: 456, y: 308)], red, width: 4)
        c.text("ask 3 gyms first!", x: 492, y: 410, size: 30, bold: true, red)
        c.line([CGPoint(x: 492, y: 422), CGPoint(x: 735, y: 418)], red, width: 3)
        context.restoreGState()

        // The pens on the ledge.
        c.fill(CGRect(x: 0, y: size.height - 22, width: size.width, height: 22), 0xb9bcb6)
        c.fill(CGRect(x: 120, y: size.height - 34, width: 92, height: 14), blue, radius: 7)
        c.fill(CGRect(x: 230, y: size.height - 33, width: 88, height: 13), red, radius: 6.5)
        c.fill(CGRect(x: 640, y: size.height - 40, width: 74, height: 22), 0x4a4d52, radius: 6)
    }

    // MARK: The chart (a screenshot of a dashboard, 600 by 450)

    private static func drawChart(_ c: Canvas, _ size: CGSize) {
        c.fill(CGRect(origin: .zero, size: size), 0xffffff)
        c.text("Class attendance", x: 32, y: 52, size: 22, bold: true, 0x111827)
        c.text("Basic-Fit Lyon 3 · members per week", x: 32, y: 76, size: 13.5, 0x6b7280)
        c.fill(CGRect(x: 440, y: 34, width: 128, height: 30), 0xecfdf3, radius: 15)
        c.text("+38 % since pilot", x: 504, y: 54, size: 12.5, bold: true, 0x15803d, align: 0.5)

        let values: [CGFloat] = [212, 205, 219, 198, 226, 262, 281, 293]
        let top: CGFloat = 110
        let bottom: CGFloat = 392
        let left: CGFloat = 70
        let right: CGFloat = 568
        for step in 0...4 {
            let y = bottom - CGFloat(step) * (bottom - top) / 4
            c.line([CGPoint(x: left, y: y), CGPoint(x: right, y: y)], 0xe5e7eb, width: 1)
            c.text("\(step * 80)", x: left - 12, y: y + 4, size: 11, 0x9ca3af, align: 1)
        }
        let slot = (right - left) / CGFloat(values.count)
        for (index, value) in values.enumerated() {
            let height = value / 320 * (bottom - top)
            let x = left + slot * CGFloat(index) + slot * 0.2
            let pilot = index >= 5
            c.fill(CGRect(x: x, y: bottom - height, width: slot * 0.6, height: height), pilot ? 0x22c55e : 0x93a4c3, radius: 5)
            c.text("W\(40 + index)", x: x + slot * 0.3, y: bottom + 20, size: 11.5, 0x6b7280, align: 0.5)
            if pilot {
                c.text("\(Int(value))", x: x + slot * 0.3, y: bottom - height - 8, size: 11.5, bold: true, 0x15803d, align: 0.5)
            }
        }
        let pilotX = left + slot * 5 - 2
        c.line([CGPoint(x: pilotX, y: top - 6), CGPoint(x: pilotX, y: bottom)], 0x111827, width: 1.2, alpha: 0.5, dash: [4, 4])
        c.text("Leagues pilot", x: pilotX + 8, y: top + 6, size: 12, bold: true, 0x111827)
    }
}
