import AVFoundation
import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class CameraHost {
    var parts: [BNUploadAttachment] = []
    var sent: [[BNAttachment]] = []
    var offline = false

    func target(_ record: String = "home") -> PhoneAttachmentTarget {
        PhoneAttachmentTarget(
            route: .init(recordID: record, workspaceID: "work", chatID: "chat"),
            upload: { part in
                self.parts.append(part)
                if self.offline { throw PhoneTestFailure("Offline") }
                var status = BNUploadStatus()
                status.received = part.offset + UInt64(part.data.count)
                status.complete = part.last
                status.path = ".context/attachments/\(part.uploadID)/\(part.name)"
                return status
            },
            send: { _, attachments in self.sent.append(attachments) })
    }
}

@MainActor @Test func a3137_noHardwareAndDeniedPermissionsNeverPresentThePicker() async {
    let camera = PhoneCamera()
    let target = CameraHost().target()
    var asks = 0
    for (available, status) in [(false, AVAuthorizationStatus.notDetermined), (true, .denied), (true, .restricted)] {
        await camera.open(for: target, available: available, authorization: status) { asks += 1; return true }
        #expect(!camera.isPresented)
        #expect(camera.problem != nil)
    }
    #expect(asks == 0)
    await camera.open(for: target, available: true, authorization: .notDetermined) { asks += 1; return false }
    #expect(asks == 1)
    #expect(!camera.isPresented)
    #expect(camera.problem?.contains("Settings") == true)
}

@MainActor @Test func a3137_cancelDiscardsTheTargetAndAnyLatePhoto() async throws {
    let camera = PhoneCamera()
    let files = PhoneAttachments()
    let host = CameraHost()
    let target = host.target()
    await camera.open(for: target, available: true, authorization: .authorized) { false }
    #expect(camera.isPresented)
    camera.isPresented = false
    camera.finish(in: files) { try a1502_jpeg() }
    #expect(files.chips(for: target).isEmpty)
    #expect(host.parts.isEmpty)
    #expect(host.sent.isEmpty)
}

@MainActor @Test func a3137_photoStaysWithTheOriginalChatAndWaitsForSend() async throws {
    let camera = PhoneCamera()
    let files = PhoneAttachments()
    let first = CameraHost()
    let second = CameraHost()
    let original = first.target()
    var current = original
    await camera.open(for: current, available: true, authorization: .notDetermined) {
        current = second.target("office")
        return true
    }
    #expect(camera.isPresented)
    #expect(camera.problem == nil)
    let jpeg = try a1502_jpeg()
    camera.finish(in: files) { jpeg }
    #expect(!camera.isPresented)
    #expect(files.ready(for: original) == nil)
    #expect(files.chips(for: current).isEmpty)
    await phoneEventually("camera photo ready") { files.ready(for: original)?.count == 1 }
    let ready = try #require(files.ready(for: original))
    #expect(first.parts.map(\.data) == [jpeg])
    #expect(first.parts.first?.workspaceID == original.route.workspaceID)
    #expect(ready.first?.mediaType == "image/jpeg")
    #expect(ready.first?.path.hasSuffix("/Photo.jpg") == true)
    #expect(first.sent.isEmpty)
    #expect(second.parts.isEmpty)
    var values = ChatValues.sample
    values.chatID = original.route.chatID
    values.workspace.id = original.route.workspaceID
    var actions = ChatActions.none
    actions.attachmentTarget = original
    #expect(try await ChatScreen.send("", values: values, actions: actions, files: ready))
    #expect(first.sent == [ready])
}

@MainActor @Test func a3137_cameraUsesExistingUploadSizeLimitAndRetry() async throws {
    let camera = PhoneCamera()
    let files = PhoneAttachments()
    let host = CameraHost()
    let target = host.target()
    await camera.open(for: target, available: true, authorization: .authorized) { false }
    camera.finish(in: files) { Data(count: Limits.attachmentMaxBytes + 1) }
    await phoneEventually("oversized photo refused") {
        if case .failed(let reason) = files.chips(for: target).first?.state { return reason.contains("Too large") }
        return false
    }
    #expect(host.parts.isEmpty)
    let oversized = try #require(files.chips(for: target).first)
    #expect(!oversized.canRetry)
    files.remove(oversized.id)

    host.offline = true
    let jpeg = try a1502_jpeg()
    await camera.open(for: target, available: true, authorization: .authorized) { false }
    camera.finish(in: files) { jpeg }
    await phoneEventually("camera upload failed") { files.chips(for: target).first?.canRetry == true }
    let chip = try #require(files.chips(for: target).first)
    host.offline = false
    files.retry(chip.id, on: target)
    await phoneEventually("camera upload retried") { files.ready(for: target)?.count == 1 }
    #expect(host.parts.map(\.uploadID) == [chip.id, chip.id])
    #expect(host.parts.map(\.data) == [jpeg, jpeg])
    #expect(host.sent.isEmpty)
}
