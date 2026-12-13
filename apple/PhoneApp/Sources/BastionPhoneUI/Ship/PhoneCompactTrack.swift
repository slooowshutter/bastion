import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.Ship

/// The host's workspace progress describes a stage, not the verdict of an individual check.
struct PhoneCompactProgress: Equatable {
    let stage: BNWorkspaceStage
    let current: Int
    let labels: [String]
    let waiting: Bool
    let action: String

    init?(_ stage: BNWorkspaceStage?, number: UInt32?, waiting: Bool = false, checksRunning: Bool = false) {
        guard let stage, let current = PhoneStageChip.pipeline.firstIndex(of: stage) else { return nil }
        switch stage {
        case .building: action = "Ship"
        case .readyForPr: action = "Create PR"
        case .inReview: action = checksRunning ? "Checks" : "Review"
        case .readyToMerge: action = "Merge"
        case .merged: action = "Merged"
        default: return nil
        }
        self.stage = stage
        self.current = current
        self.waiting = waiting && stage != .merged
        var labels = PhoneShip.trackLabels
        if let number, number > 0, stage != .building && stage != .readyForPr,
           let pr = PhoneStageChip.pipeline.firstIndex(of: .readyForPr) {
            labels[pr] = "PR #\(number)"
        }
        self.labels = labels
    }

    var spoken: String {
        var words = labels.prefix(current).map { "\($0) stage complete" }
        if current < labels.count {
            words.append("\(labels[current]) \(waiting ? "waiting for you" : "current")")
        }
        return words.joined(separator: ", ")
    }

    static func fits(height: CGFloat) -> Bool {
        // Leave room for a full composer, a turn and the existing Ship actions.
        let composer = PhoneTheme.Composer.textLine * CGFloat(PhoneTheme.Composer.maxLines)
            + PhoneTheme.Composer.textTop * 2 + PhoneTheme.Composer.rowHeight + PhoneTheme.Composer.bottom
        let chrome = PhoneTheme.ChatsSheet.headHeight + PhoneTheme.Metric.tap + S.buttonHeight
        return height - chrome - composer >= composer
    }
}

struct PhoneCompactTrack: View {
    let progress: PhoneCompactProgress

    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar(names: true)
            bar(names: false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: progress.spoken))
    }

    private func bar(names: Bool) -> some View {
        HStack(spacing: S.gap / 2) {
            ForEach(progress.labels.indices, id: \.self) { index in
                let current = index == progress.current
                let active = index < progress.current || current
                VStack(spacing: PhoneTheme.Workspaces.rowLineGap) {
                    Capsule()
                        .fill(C.lineStrong)
                        .overlay(alignment: .leading) {
                            if active {
                                GeometryReader { proxy in
                                    let half = current && !progress.waiting
                                    Capsule().fill(progress.stage == .merged ? C.add : C.accent)
                                        .frame(width: half ? proxy.size.width / 2 : proxy.size.width)
                                }
                            }
                        }
                        .frame(height: PhoneTheme.Workspaces.rowLineGap)
                    if names {
                        Text(verbatim: progress.labels[index])
                            .phoneFont(S.branchSize, current ? .semibold : .regular)
                            .foregroundStyle(current ? C.text : C.soft)
                            .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

struct PhoneTrackButton: View {
    let progress: PhoneCompactProgress
    let open: @MainActor () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: S.gap) {
                PhoneCompactTrack(progress: progress)
                let tint = progress.stage == .readyToMerge || progress.stage == .merged ? C.add : C.accent
                HStack(spacing: S.gap / 2) {
                    if progress.waiting {
                        PhoneDot(color: tint, size: PhoneTheme.Workspaces.machineDot, pulses: true)
                    }
                    Text(verbatim: progress.action)
                        .phoneFont(S.chipSize, .semibold)
                        .foregroundStyle(tint)
                        .fixedSize()
                }
                .padding(.horizontal, S.gap)
                .frame(minHeight: S.chipHeight)
                .background(tint.opacity(PhoneTheme.Stage.wash), in: Capsule())
            }
            .padding(.horizontal, S.side)
            .frame(minHeight: PhoneTheme.Metric.tap)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: "\(progress.spoken), \(progress.action)"))
        .accessibilityHint("Opens Ship to review this branch")
        .accessibilityIdentifier("chat.ship.track")
    }
}
