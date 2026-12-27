import AppKit

@MainActor package let bastionMark: NSImage? = {
    guard let image = Bundle.module.image(forResource: "bastion-mark") else {
        NSLog("Could not load bastion-mark.png from %@", Bundle.module.bundlePath)
        return nil
    }
    return image
}()
