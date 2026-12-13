import Foundation

/// Card S3201 (CONTRACTS-32.md section 6). What a project shows where it is listed, on the Mac and on the iPhone:
/// the image that travels with it, or a tile with its first letter on a tint of a color chosen from its name, the
/// same on every device. Each app draws it; the numbers of the look are here so that both draw the same tile.
public enum ProjectFace: Equatable, Sendable {
    /// A square PNG, at most `Limits.projectIconSides[0]` pixels, drawn by a Mac (`Project.icon.image`).
    case image(Data)
    /// The first letter or digit of the name, in upper case, and its color (`colors`), as 0xRRGGBB.
    case letter(String, color: UInt32)

    /// Notion's colors of a page icon: grey, brown, orange, yellow, green, blue, purple, pink, red.
    public static let colors: [UInt32] = [0x9B9B9B, 0xBA856F, 0xE99A5C, 0xCA9849, 0x64B886, 0x5E9BDD, 0xA57BD9, 0xD46A9F, 0xE0675F]
    /// The corner of the tile, and of the square an image is drawn in, as a share of its side.
    public static let cornerRatio: Double = 0.25
    /// The opacity of the color under the letter.
    public static let tintAlpha: Double = 0.18
    /// The height of the letter, as a share of the side.
    public static let letterRatio: Double = 0.56

    /// The face of `project`: its image when it has one and the owner did not pick the letter, else its letter
    /// tile. nil for no project.
    public static func of(_ project: BNProject?) -> ProjectFace? {
        guard let project else { return nil }
        if project.hasIcon, !project.icon.image.isEmpty, project.icon.pick != "letter" {
            return .image(project.icon.image)
        }
        return letter(of: project.name)
    }

    /// The letter tile of a name: its first letter or digit in upper case (`#` when it has none), and a color
    /// chosen by FNV-1a over the UTF-8 of the name in lower case, so every device picks the same one.
    public static func letter(of name: String) -> ProjectFace {
        let first = name.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "#"
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in name.lowercased().utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
        }
        return .letter(first, color: colors[Int(hash % UInt64(colors.count))])
    }
}
