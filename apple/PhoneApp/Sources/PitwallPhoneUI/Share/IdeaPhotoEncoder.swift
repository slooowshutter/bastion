import CoreGraphics
import Foundation
import PitwallKit

// Card A1502 (CONTRACTS-15.md 4.2, 5.4). One photo of an idea as it goes to
// the host: JPEG, its long edge at most `Limits.ideaPhotoEdge`, at most
// `Limits.ideaPhotoMaxBytes`. The app and the share extension both use it.

/// A photo ready to send.
public struct EncodedPhoto: Equatable, Sendable {
    /// JPEG bytes.
    public var data: Data
    public var width: Int
    public var height: Int

    public init(data: Data, width: Int, height: Int) {
        self.data = data
        self.width = width
        self.height = height
    }
}

/// Why a photo cannot be added.
public enum IdeaPhotoError: Error, Equatable, Sendable, CustomStringConvertible {
    /// Not an image that ImageIO reads.
    case unreadable
    /// Above the limit even at a long edge of 640.
    case tooLarge

    public var description: String {
        switch self {
        case .unreadable: "This photo could not be added."
        case .tooLarge: "This photo is too large."
        }
    }
}

public enum IdeaPhotoEncoder {
    /// From the bytes of an image file (HEIC, PNG, JPEG…): read with ImageIO
    /// as a thumbnail of `Limits.ideaPhotoEdge` with its transform applied,
    /// then JPEG at 0.8; above `Limits.ideaPhotoMaxBytes`, 0.6, then the long
    /// edge times 0.8 at each step, never below 640.
    public static func encode(_ file: Data) throws -> EncodedPhoto {
        notBuilt("A1502")
    }

    /// From an image already drawn (the window of a screenshot, 4.6), by the
    /// same steps.
    public static func encode(_ image: CGImage) throws -> EncodedPhoto {
        notBuilt("A1502")
    }
}
