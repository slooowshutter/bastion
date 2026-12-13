import AVFoundation
import Foundation
import Observation
#if os(iOS)
import UIKit
#endif

@MainActor @Observable
final class PhoneCamera {
    private var target: PhoneAttachmentTarget?
    private var asking = false
    var problem: String?

    var isPresented: Bool {
        get { target != nil }
        set { if !newValue { target = nil } }
    }

    #if os(iOS)
    func open(for target: PhoneAttachmentTarget) async {
        await open(for: target, available: UIImagePickerController.isSourceTypeAvailable(.camera),
                   authorization: AVCaptureDevice.authorizationStatus(for: .video)) {
            await AVCaptureDevice.requestAccess(for: .video)
        }
    }
    #endif

    func open(for target: PhoneAttachmentTarget, available: Bool, authorization: AVAuthorizationStatus,
              ask: () async -> Bool) async {
        guard !asking, !isPresented else { return }
        problem = nil
        guard available else {
            problem = "This device has no available camera. Choose Photos or Files instead."
            return
        }
        asking = true
        defer { asking = false }
        let allowed = authorization == .notDetermined ? await ask() : authorization == .authorized
        guard allowed else {
            problem = "Camera access is off. Check Bastion’s camera permission in Settings or choose Photos or Files."
            return
        }
        // The permission prompt or picker can outlive the chat that opened it.
        self.target = target
    }

    func finish(in files: PhoneAttachments, jpeg: @escaping @Sendable () throws -> Data) {
        guard let target else { return }
        self.target = nil
        // Release the full-resolution image even if another upload is waiting for Retry.
        let photo = Task.detached(priority: .userInitiated) { try jpeg() }
        let name = "Photo.jpg"
        files.add(name: name, to: target) {
            PhoneAttachmentFile(name: name, data: try await photo.value)
        }
    }
}
