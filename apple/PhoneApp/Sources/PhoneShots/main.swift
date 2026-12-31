// PhoneShots <folder>: writes workspaces.png, chat.png and terminal.png, each
// screen of the iPhone app with the sample data, drawn on the Mac with
// `PhoneSnapshot`. For a builder in the sandbox, which has no Simulator.
// PHONE_SHOTS_MODE=light draws them in Light mode; dark is the default.
// Card A1502: and the card of the share extension, share-*.png.
import Foundation
import BastionPhoneUI

#if os(macOS)
let folder = CommandLine.arguments.dropFirst().first ?? "."
PhoneRoot.useStudioAppearance()
PhoneSnapshot.colorScheme = ProcessInfo.processInfo.environment["PHONE_SHOTS_MODE"] == "light" ? .light : .dark
do {
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    for screen in PhoneScreen.allCases {
        let png = try PhoneSnapshot.png(of: screen)
        let path = (folder as NSString).appendingPathComponent("\(screen.rawValue).png")
        try png.write(to: URL(fileURLWithPath: path))
        print(path)
    }
    for shot in ShareCardShot.allCases {
        let path = (folder as NSString).appendingPathComponent("\(shot.rawValue).png")
        try shot.png().write(to: URL(fileURLWithPath: path))
        print(path)
    }
} catch {
    FileHandle.standardError.write(Data("PhoneShots failed: \(error)\n".utf8))
    exit(1)
}
#else
// The tool exists on the Mac only; the package still has to build for the phone.
FileHandle.standardError.write(Data("PhoneShots draws on the Mac only.\n".utf8))
exit(1)
#endif
