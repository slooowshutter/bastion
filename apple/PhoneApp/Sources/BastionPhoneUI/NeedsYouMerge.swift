import BastionKit
import SwiftUI

struct NeedsYouMerge: Identifiable, Equatable, Sendable {
    let target: PhoneArchiveTarget
    let machine: PhoneMachine
    let number: UInt32?

    var id: PhoneGitKey { target.id }

    var detail: String {
        [number.map { "PR #\($0)" }, target.branch, machine.name]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @MainActor static func rows(on host: PhoneHost) -> [Self] {
        host.work.workspaces.compactMap { workspace in
            let key = PhoneGitKey(recordID: host.id, workspaceID: workspace.workspaceID)
            guard let progress = host.work.progress[key.workspaceID], progress.workspaceID == key.workspaceID,
                progress.stage == .readyToMerge, let target = PhoneShip.target(on: [host], key)
            else { return nil }
            return Self(target: target, machine: PhoneRoot.machine(of: host.record), number: PhoneShip.reference(in: progress))
        }
    }

    /// The live git stream in Ship checks the branch, checks and review again.
    @MainActor func current(on hosts: [PhoneHost]) -> Bool {
        guard let host = hosts.first(where: { $0.id == id.recordID }) else { return false }
        return Self.rows(on: host).contains(self)
    }
}

private typealias N = PhoneTheme.NeedsYou
private typealias C = PhoneTheme.Color

struct NeedsYouMergeRow: View {
    let row: NeedsYouMerge
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: N.buttonGap))
            : AnyLayout(HStackLayout(spacing: N.buttonGap))
        layout {
            VStack(alignment: .leading, spacing: N.labelGap) {
                Text(verbatim: row.target.name)
                    .phoneFont(N.titleSize, .semibold)
                    .foregroundStyle(C.text)
                    .lineLimit(2)
                if let progress = PhoneCompactProgress(.readyToMerge, number: row.number, waiting: true) {
                    PhoneCompactTrack(progress: progress)
                }
                Text(verbatim: row.detail)
                    .phoneFont(N.metaSize)
                    .foregroundStyle(C.soft)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("Merge")
                .phoneFont(N.buttonSize, .semibold)
                .foregroundStyle(C.add)
                .padding(.horizontal, N.buttonSide)
                .frame(minHeight: N.laterHeight)
                .background(C.add.opacity(PhoneTheme.Machines.glyphWash), in: Capsule())
                .fixedSize()
        }
        .padding(.vertical, N.cardVertical)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
