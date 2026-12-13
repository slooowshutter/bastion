import BastionKit
import CoreTransferable
import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct PhoneAttachmentTarget: Sendable {
    struct Route: Hashable, Sendable {
        let recordID: String
        let workspaceID: String
        let chatID: String
    }

    let route: Route
    let upload: @MainActor @Sendable (BNUploadAttachment) async throws -> BNUploadStatus
    let send: @MainActor @Sendable (String, [BNAttachment]) async throws -> Void
}

/// Keep only the bytes if the host asks us to retry. Photos supplies a
/// temporary file so a large original need not be loaded into memory.
struct PhoneAttachmentFile: Transferable, Sendable {
    let name: String
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try await read(received.file)
        }
    }

    static func read(_ url: URL) async throws -> Self {
        let reader = Task.detached(priority: .userInitiated) { try readSelectedFile(url) }
        return try await withTaskCancellationHandler {
            try await reader.value
        } onCancel: { reader.cancel() }
    }

    private static func readSelectedFile(_ url: URL) throws -> Self {
        try Task.checkCancellation()
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else { throw CocoaError(.fileReadUnknown) }
        if let size = info.fileSize, size > Limits.attachmentMaxBytes { throw AttachmentUploadError.tooLarge(bytes: size) }

        // The size from a file provider can be stale. Stop at the first
        // extra byte even if the file grew after the check.
        let handle = try FileHandle(forReadingFrom: url)
        var data = Data()
        do {
            while let part = try handle.read(upToCount: min(Limits.uploadChunkMaxBytes, Limits.attachmentMaxBytes - data.count + 1)),
                  !part.isEmpty {
                try Task.checkCancellation()
                data.append(part)
                guard data.count <= Limits.attachmentMaxBytes else { throw AttachmentUploadError.tooLarge(bytes: data.count) }
            }
        } catch {
            try handle.close()
            throw error
        }
        try handle.close()
        return Self(name: url.lastPathComponent, data: data)
    }
}

@MainActor @Observable
final class PhoneAttachments {
    struct Chip: Identifiable {
        enum State: Equatable {
            case waiting
            case reading
            case uploading(Double)
            case ready(BNAttachment)
            case failed(String)
        }

        let id = BastionID.make()
        let route: PhoneAttachmentTarget.Route
        var name: String
        var state: State = .waiting
        fileprivate var retry: PhoneAttachmentFile?
        var canRetry: Bool { retry != nil }
    }

    private struct Pending {
        let id: String
        let target: PhoneAttachmentTarget
        let read: @Sendable () async throws -> PhoneAttachmentFile
    }

    private var items: [Chip] = []
    @ObservationIgnored private var pending: [Pending] = []
    @ObservationIgnored private var current: (id: String, task: Task<Void, Never>)?

    deinit { current?.task.cancel() }

    func chips(for target: PhoneAttachmentTarget?) -> [Chip] {
        items.filter { $0.route == target?.route }
    }

    /// An empty list is a text prompt. Nil means the entire draft must wait.
    func ready(for target: PhoneAttachmentTarget?) -> [BNAttachment]? {
        var ready: [BNAttachment] = []
        for chip in chips(for: target) {
            guard case .ready(let file) = chip.state else { return nil }
            ready.append(file)
        }
        return ready
    }

    func add(name: String, to target: PhoneAttachmentTarget, read: @escaping @Sendable () async throws -> PhoneAttachmentFile) {
        let chip = Chip(route: target.route, name: name)
        items.append(chip)
        pending.append(Pending(id: chip.id, target: target, read: read))
        advance()
    }

    func remove(_ id: String) {
        if current?.id == id { current?.task.cancel() }
        pending.removeAll { $0.id == id }
        items.removeAll { $0.id == id }
        advance()
    }

    func retry(_ id: String, on target: PhoneAttachmentTarget) {
        guard let i = items.firstIndex(where: { $0.id == id && $0.route == target.route }),
              let file = items[i].retry else { return }
        items[i].retry = nil
        items[i].state = .waiting
        pending.insert(Pending(id: id, target: target, read: { file }), at: 0)
        advance()
    }

    /// Only read one selection at a time. A failed upload holds the rest
    /// of its draft until Retry or Remove, so only one file needs a copy.
    private func advance() {
        guard current == nil else { return }
        let blocked = Set(items.filter(\.canRetry).map(\.route))
        guard let next = pending.firstIndex(where: { !blocked.contains($0.target.route) }) else { return }
        let job = pending.remove(at: next)
        let id = job.id
        change(id) { $0.state = .reading }
        let task = Task { [weak self] in
            defer {
                self?.current = nil
                self?.advance()
            }
            var file: PhoneAttachmentFile?
            do {
                try Task.checkCancellation()
                let selected = try await job.read()
                try Task.checkCancellation()
                guard selected.data.count <= Limits.attachmentMaxBytes else {
                    throw AttachmentUploadError.tooLarge(bytes: selected.data.count)
                }
                file = selected
                self?.change(id) {
                    $0.name = selected.name
                    $0.state = .uploading(0)
                }
                let block = try await AttachmentUpload.send(
                    selected.data, name: selected.name, mediaType: AttachmentUpload.mediaType(forFileName: selected.name),
                    workspaceID: job.target.route.workspaceID, uploadID: id,
                    through: { part in
                        try Task.checkCancellation()
                        return try await job.target.upload(part)
                    },
                    progress: { [weak self] share in
                        guard share < 1 else { return }
                        Task { @MainActor in
                            self?.change(id) {
                                if case .uploading = $0.state { $0.state = .uploading(share) }
                            }
                        }
                    })
                self?.change(id) { $0.state = .ready(block) }
            } catch {
                guard !Task.isCancelled else { return }
                self?.change(id) {
                    $0.retry = file
                    if case AttachmentUploadError.tooLarge = error {
                        $0.state = .failed("Too large. Limit \(Limits.attachmentMaxBytes.formatted(.byteCount(style: .file))).")
                    } else if file == nil {
                        $0.state = .failed("Could not read. Choose again.")
                    } else {
                        $0.state = .failed((error as? CommandError)?.message ?? "Upload failed")
                    }
                }
            }
        }
        current = (id, task)
    }

    private func change(_ id: String, _ update: (inout Chip) -> Void) {
        if let index = items.firstIndex(where: { $0.id == id }) { update(&items[index]) }
    }
}

struct PhoneAttachmentButton: View {
    let files: PhoneAttachments
    let target: PhoneAttachmentTarget
    let openTerminal: (@MainActor () -> Void)?
    let changes: PhoneChangesEntry?
    @Environment(\.isEnabled) private var enabled
    @State private var choosingAction = false
    @State private var picked: PhoneAttachmentAction?
    @State private var showingChanges: PhoneChangesEntry?
    @State private var choosingFiles = false
    @State private var choosingPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    #if os(iOS)
    @State private var camera = PhoneCamera()
    #endif

    private func available(_ action: PhoneAttachmentAction) -> Bool {
        action.available(on: target.route, thread: openTerminal == nil, changes: changes?.id)
    }

    /// Wait for dismissal so iOS never presents a picker over the outgoing sheet.
    private func runPickedAction() {
        defer { picked = nil }
        guard let picked, enabled, available(picked) else { return }
        switch picked {
        case .camera:
            #if os(iOS)
            Task { await camera.open(for: target) }
            #endif
        case .photos: choosingPhotos = true
        case .files: choosingFiles = true
        case .terminal: openTerminal?()
        case .changes: showingChanges = changes
        }
    }

    var body: some View {
        Button { choosingAction = true } label: {
            Image(systemName: "paperclip")
                .phoneFont(PhoneTheme.Composer.attachIcon)
                .foregroundStyle(PhoneTheme.Color.mute)
                .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Composer.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel("Attach")
        .accessibilityIdentifier("composer.attach")
        .sheet(isPresented: $choosingAction, onDismiss: runPickedAction) {
            PhoneAttachmentSheet(terminal: available(.terminal), changes: available(.changes)) { action in
                picked = action
                choosingAction = false
            }
        }
        .sheet(item: $showingChanges) { entry in
            PhoneChangesSheet(entry: available(.changes) && entry.id == changes?.id ? entry : nil)
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $camera.isPresented) {
            IdeaCamera(
                taken: { image in camera.finish(in: files) { try IdeaCamera.jpeg(image) } },
                canceled: { camera.isPresented = false }
            )
            .ignoresSafeArea()
        }
        .alert("Camera unavailable", isPresented: Binding(
            get: { camera.problem != nil }, set: { if !$0 { camera.problem = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: camera.problem ?? "")
        }
        #endif
        .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                for url in urls {
                    files.add(name: url.lastPathComponent, to: target) { try await PhoneAttachmentFile.read(url) }
                }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    files.add(name: "File", to: target) { throw error }
                }
            }
        }
        .photosPicker(isPresented: $choosingPhotos, selection: $photos, selectionBehavior: .ordered,
                      matching: .images, preferredItemEncoding: .compatible)
        .onChange(of: photos) { _, selected in
            guard !selected.isEmpty else { return }
            photos = []
            for item in selected {
                files.add(name: "Photo", to: target) {
                    guard let photo = try await item.loadTransferable(type: PhoneAttachmentFile.self) else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    return photo
                }
            }
        }
    }
}

struct PhoneAttachmentChips: View {
    private typealias C = PhoneTheme.Color
    private typealias Z = PhoneTheme.Composer
    let files: PhoneAttachments
    let target: PhoneAttachmentTarget

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Z.pillSide) {
                ForEach(files.chips(for: target)) { chip in
                    HStack(spacing: Z.arrowGap) {
                        VStack(alignment: .leading) {
                            Text(verbatim: chip.name).lineLimit(1).truncationMode(.middle).foregroundStyle(C.text)
                            status(chip.state)
                        }
                        .frame(maxWidth: 180, alignment: .leading)
                        if chip.canRetry {
                            Button("Retry") { files.retry(chip.id, on: target) }
                                .foregroundStyle(C.accent)
                                .frame(minHeight: PhoneTheme.Metric.tap)
                                .accessibilityIdentifier("composer.attachment.retry")
                        }
                        Button { files.remove(chip.id) } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(C.mute)
                                .frame(width: PhoneTheme.Metric.tap, height: PhoneTheme.Metric.tap)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Remove \(chip.name)")
                        .accessibilityIdentifier("composer.attachment.remove")
                    }
                    .padding(.leading, Z.pillSide)
                    .background(C.raised, in: RoundedRectangle(cornerRadius: Z.pillSide))
                }
            }
            .padding(.horizontal, Z.textSide)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, Z.textTop)
        .phoneFont(Z.pillSize)
        .buttonStyle(PhonePlainStyle())
    }

    @ViewBuilder private func status(_ state: PhoneAttachments.Chip.State) -> some View {
        switch state {
        case .waiting: Text("Waiting…").foregroundStyle(C.soft)
        case .reading: Text("Reading…").foregroundStyle(C.soft)
        case .uploading(let share): Text("Uploading \(Int(share * 100))%").foregroundStyle(C.soft)
        case .ready: Text("Ready").foregroundStyle(C.add)
        case .failed(let reason): Text(verbatim: reason).lineLimit(2).foregroundStyle(C.del)
        }
    }
}
