import AppKit
import BastionKit
import Foundation

@testable import BastionMacUI

// Part 32 (CONTRACTS-32.md): what the tests of S3201, A3202 and A3203 share. Files of a project as the host reads
// them, and a host that answers the commands of the icons as the engine would.

/// An SVG square of `side` in `color` (CSS hex).
func iconSVG(_ side: Int = 32, color: String = "#e0675f") -> Data {
    Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="\#(side)" height="\#(side)" viewBox="0 0 \#(side) \#(side)"><rect width="\#(side)" height="\#(side)" fill="\#(color)"/></svg>"#.utf8)
}

/// v0's `icon.svg`, styled with CSS that macOS does not read: it draws nothing.
let iconCSSOnlySVG = Data(
    #"<svg width="180" height="180" viewBox="0 0 180 180" fill="none" xmlns="http://www.w3.org/2000/svg"><style>@media (prefers-color-scheme: light) { .b { fill: black; } }</style><rect class="b" width="180" height="180"/></svg>"#.utf8)

/// A PNG of `width` by `height` in one color, drawn by CoreGraphics.
func iconPNG(_ width: Int, _ height: Int, red: CGFloat = 0.2, green: CGFloat = 0.4, blue: CGFloat = 0.9) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(srgbRed: red, green: green, blue: blue, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

/// The bitmap of PNG bytes, to read its pixels.
func iconBitmap(_ data: Data) -> NSBitmapImageRep? {
    NSBitmapImageRep(data: data)
}

func foundIcon(_ path: String, _ kind: BNFoundIconKind, _ format: String, _ width: UInt32 = 0, _ height: UInt32 = 0, stock: Bool = false, byItself: Bool = true) -> BNFoundIcon {
    var icon = BNFoundIcon()
    icon.path = path
    icon.kind = kind
    icon.format = format
    icon.width = width
    icon.height = height
    icon.bytes = 100
    icon.stock = stock
    icon.byItself = byItself
    return icon
}

/// A host that answers `list_project_icons`, `read_project_icon_file` and `set_project_icon` from what it holds,
/// and keeps every command it was sent, in order.
@MainActor
final class IconHost {
    var icons: [BNFoundIcon] = []
    var files: [String: Data] = [:]
    /// Sent with each answer of `set_project_icon`; nil: the project of the command, with the icon it sets.
    var refuse: String?
    private(set) var sent: [(body: BNCommand.OneOf_Body, hostID: String)] = []

    var sets: [BNSetProjectIcon] {
        sent.compactMap { if case .setProjectIcon(let set) = $0.body { set } else { nil } }
    }

    var reads: [String] {
        sent.compactMap { if case .readProjectIconFile(let read) = $0.body { read.path } else { nil } }
    }

    var lists: Int {
        sent.count { if case .listProjectIcons = $0.body { true } else { false } }
    }

    var run: ProjectIconMaker.Run {
        { [weak self] body, hostID in
            guard let self else { return .failure(CommandFailure(message: "gone")) }
            return self.answer(body, hostID)
        }
    }

    private func answer(_ body: BNCommand.OneOf_Body, _ hostID: String) -> Result<BNCommandResult.OneOf_Result, CommandFailure> {
        sent.append((body, hostID))
        switch body {
        case .listProjectIcons(let list):
            var answer = BNProjectIconList()
            answer.projectID = list.projectID
            answer.icons = icons
            return .success(.projectIcons(answer))
        case .readProjectIconFile(let read):
            guard let data = files[read.path] else { return .failure(CommandFailure(message: "no file \(read.path)")) }
            var answer = BNProjectIconFile()
            answer.projectID = read.projectID
            answer.path = read.path
            answer.data = data
            return .success(.projectIconFile(answer))
        case .setProjectIcon(let set):
            if let refuse { return .failure(CommandFailure(message: refuse)) }
            var project = BNProject()
            project.projectID = set.projectID
            project.icon.pick = set.pick
            project.icon.source = set.source
            project.icon.image = set.image
            return .success(.project(project))
        default:
            return .failure(CommandFailure(message: "not an icon command"))
        }
    }
}
