import BastionKit
import SwiftUI

struct DataAgentBar: View {
    @ObservedObject var model: DataModel
    let result: BNDataResult?
    var redis: (browser: RedisBrowserModel, revision: UUID)?
    var shape: DataShapeAttachment?
    @State private var proposal: DataAgentProposal?
    @State private var approved: DataAgentProposal?
    @State private var work: Task<Void, Never>?
    @State private var message: String?

    private var title: String {
        if redis != nil { return "Attach key label…" }
        if shape != nil { return "Attach JSON shape…" }
        return switch model.page {
        case .rows: "Attach selection…"
        case .console: "Attach result…"
        case .structure, .sql: "Attach definition…"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if redis != nil {
                controls
                if let proposal {
                    ScrollView {
                        DataAgentPreview(proposal: proposal, confirm: {
                            guard self.proposal === proposal, work == nil else { return }
                            approved = proposal
                            self.proposal = nil
                            confirm()
                        }, cancel: clear, inline: true)
                    }
                    .onExitCommand(perform: clear)
                }
            } else {
                controls.sheet(item: $proposal, onDismiss: confirm) { preview in
                    DataAgentPreview(proposal: preview, confirm: {
                        guard proposal === preview else { return }
                        approved = preview
                        proposal = nil
                    }, cancel: clear)
                }
            }
        }
        .onChange(of: redis?.revision) { clear() }
        .onChange(of: model.exportID) { clear() }
        .onChange(of: model.selectedRows) { clear() }
        .onDisappear(perform: clear)
    }

    private var production: Bool {
        if let redis {
            return redis.browser.selected.map { DataAgentFile.isProduction($0.tag, sources: [$0.source]) } ?? false
        }
        return model.selected.map { DataAgentFile.isProduction($0.tag, sources: $0.sources) } ?? false
    }

    private var controls: some View {
        let blocked = production
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                if let result { DataExportBar(model: model, result: result) }
                if proposal == nil {
                    Button(action: preview) {
                        Label(title, systemImage: "paperclip")
                    }
                    .buttonStyle(.borderless).fixedSize().padding(.trailing, 12)
                    .accessibilityIdentifier(shape != nil ? "data.shape.attach" : redis == nil ? "data.agent.preview" : "data.redis.attach")
                    .help(blocked ? DataAgentError.production.rawValue : "Preview what will be attached to this workspace’s chat.")
                    .disabled(blocked || model.busy || work != nil || (redis?.browser.busy ?? (model.page == .rows && model.selectedRows.isEmpty)))
                }
            }
            if blocked {
                Text(verbatim: DataAgentError.production.rawValue).foregroundStyle(DataLook.red)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: DataAgentError.production.rawValue))
                    .accessibilityIdentifier("data.agent.production")
            } else if let message {
                Text(verbatim: message).foregroundStyle(DataLook.soft)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12)
                    .accessibilityIdentifier("data.agent.status")
            }
        }
        .font(DataLook.ui(12))
    }

    private func preview() {
        guard work == nil, proposal == nil else { return }
        message = nil
        work = Task {
            do {
                let ready: DataAgentProposal
                if let redis {
                    ready = try await DataAgentProposal.prepare(model, redis: redis.browser, revision: redis.revision)
                } else {
                    ready = try await DataAgentProposal.prepare(model, shape: shape)
                }
                guard !Task.isCancelled else { return }
                proposal = ready
            } catch {
                guard !Task.isCancelled else { return }
                message = (error as? DataAgentError ?? .invalid).rawValue
            }
            work = nil
        }
    }

    private func confirm() {
        guard let ready = approved, work == nil else { return }
        approved = nil
        work = Task {
            do {
                try await ready.confirm(from: model)
                message = "Check the upload in “\(ready.target.title)” before sending. No message sent."
            } catch {
                guard !Task.isCancelled else { return }
                message = (error as? DataAgentError ?? .changed).rawValue
            }
            work = nil
        }
    }

    private func clear() {
        work?.cancel()
        work = nil
        approved?.cancel()
        approved = nil
        proposal?.cancel()
        proposal = nil
        message = nil
    }
}

struct DataAgentPreview: View {
    let proposal: DataAgentProposal
    let confirm: () -> Void
    let cancel: () -> Void
    var inline = false

    var body: some View {
        let target = proposal.target, file = proposal.file
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: "“\(target.title)” on \(target.machine) · \(target.agent.agentID) · \(target.model)")
                .font(DataLook.ui(13, .medium)).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("data.agent.destination")
            Text(verbatim: "\(file.label) · \(file.text.utf8.count.formatted()) of \(Limits.attachmentMaxBytes.formatted()) bytes. \(file.disclosure)")
            if let counts = file.previewCounts {
                Text(verbatim: counts)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("data.agent.counts")
            }
            ScrollView([.horizontal, .vertical]) {
                Text(verbatim: file.text)
                    .font(DataLook.mono()).fixedSize().padding(8)
                    .accessibilityIdentifier("data.agent.contents")
            }
            .frame(minHeight: 64, idealHeight: 100, maxHeight: 170)
            .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 6))
            Text(verbatim: "Check for personal or sensitive data. Removing the chip won’t delete the file from \(target.machine). Sending later may share it with a provider Bastion can’t verify.")
                .foregroundStyle(DataLook.soft)
                .accessibilityIdentifier("data.agent.warning")
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction).accessibilityIdentifier("data.agent.cancel")
                Button("Upload to chat", action: confirm).buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("data.agent.confirm")
            }
        }
        .font(DataLook.ui(12))
        .foregroundStyle(DataLook.text)
        .buttonStyle(.automatic)
        .padding(12)
        .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 10))
        .padding(16).frame(width: inline ? nil : 520)
    }
}
