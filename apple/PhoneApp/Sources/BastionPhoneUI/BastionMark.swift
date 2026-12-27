import SwiftUI

#if os(iOS)
import UIKit
#else
import AppKit
#endif

@MainActor let bastionMark: Image? = {
    #if os(iOS)
        if let image = UIImage(named: "bastion-mark", in: .module, compatibleWith: nil) {
            return Image(uiImage: image)
        }
    #else
        if let image = Bundle.module.image(forResource: "bastion-mark") {
            return Image(nsImage: image)
        }
    #endif
    NSLog("Could not load bastion-mark.png from %@", Bundle.module.bundlePath)
    return nil
}()
