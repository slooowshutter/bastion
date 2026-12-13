import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

extension PhoneStageChip {
    static let pipeline: [BNWorkspaceStage] = [.building, .readyForPr, .inReview, .readyToMerge, .merged]

    static func symbol(_ stage: BNWorkspaceStage) -> String {
        switch stage {
        case .building: "hammer"
        case .readyForPr: "arrow.triangle.pull"
        case .inReview: "eye"
        case .readyToMerge: "arrow.triangle.merge"
        case .merged: "checkmark.circle"
        case .closed: "xmark.circle"
        case .idea: "lightbulb"
        default: "circle.dashed"
        }
    }

    static func color(_ stage: BNWorkspaceStage) -> Color {
        switch stage {
        case .building: C.blue
        case .readyForPr: C.orange
        case .inReview: C.amber
        case .readyToMerge: C.add
        case .merged: C.merged
        default: C.mute
        }
    }
}

struct PhoneHomePipeline: Equatable {
    let counts: [BNWorkspaceStage: Int]
    let partial: Bool
    var total: Int { counts.values.reduce(0, +) }

    init(_ values: PhoneHomeValues) {
        let current = Set(values.machines.compactMap { machine in
            machine.link == .connected && (values.syncedRecordIDs?.contains(machine.recordID) ?? (values.waiting?.stale != true))
                ? machine.recordID : nil
        })
        var seen = Set<PhoneGitKey>()
        var result: [BNWorkspaceStage: Int] = [:]
        for row in values.rows {
            guard !row.recordID.isEmpty, !row.workspace.id.isEmpty, current.contains(row.recordID),
                  let stage = row.stage, PhoneStageChip.pipeline.contains(stage),
                  seen.insert(PhoneGitKey(recordID: row.recordID, workspaceID: row.workspace.id)).inserted else { continue }
            result[stage, default: 0] += 1
        }
        counts = result
        partial = current.count < values.machines.count
    }
}

struct PhoneHomePipelineCard: View {
    let pipeline: PhoneHomePipeline
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let total = pipeline.total
        if total > 0 {
            VStack(alignment: .leading, spacing: H.gap) {
                ViewThatFits(in: .horizontal) {
                    HStack { title; Spacer(minLength: H.gap); count(total) }.fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading) { title; count(total) }
                }
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        ForEach(PhoneStageChip.pipeline, id: \.self) { stage in
                            let n = pipeline.counts[stage, default: 0]
                            if n > 0 {
                                PhoneStageChip.color(stage).frame(width: proxy.size.width * CGFloat(n) / CGFloat(total))
                            }
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: PhoneTheme.Home.talkDot)
                .accessibilityHidden(true)
                if textSize < .xxLarge {
                    HStack(alignment: .top, spacing: H.gap) {
                        ForEach(PhoneStageChip.pipeline, id: \.self) { stage in
                            VStack(alignment: .leading) {
                                figure(stage)
                                label(stage)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .combine)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: H.gap) {
                        ForEach(PhoneStageChip.pipeline, id: \.self) { stage in
                            HStack {
                                label(stage)
                                Spacer()
                                figure(stage)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .padding(H.gap)
            .background(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).fill(C.surface))
            .overlay(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).stroke(C.line))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home.pipeline")
            .padding(.top, H.sectionTop)
        }
    }

    private var title: some View {
        Text("The way to main").phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
            .accessibilityAddTraits(.isHeader)
    }

    private func count(_ total: Int) -> some View {
        Text(verbatim: (total == 1 ? "1 workspace" : "\(total) workspaces") + (pipeline.partial ? " · Synced Macs only" : ""))
            .phoneFont(H.detailSize).foregroundStyle(C.soft)
    }

    private func figure(_ stage: BNWorkspaceStage) -> some View {
        let n = pipeline.counts[stage, default: 0]
        return HStack(spacing: 4) {
            Image(systemName: PhoneStageChip.symbol(stage))
                .phoneFont(H.detailSize, .medium).foregroundStyle(PhoneStageChip.color(stage)).accessibilityHidden(true)
            Text(verbatim: String(n)).monospacedDigit().phoneFont(H.sectionSize, .semibold)
                .foregroundStyle(n == 0 ? C.mute : C.text)
        }
        .fixedSize()
    }

    private func label(_ stage: BNWorkspaceStage) -> some View {
        Text(verbatim: PhoneStageChip.word(stage) ?? "")
            .phoneFont(H.detailSize).foregroundStyle(C.soft)
            .fixedSize(horizontal: false, vertical: true)
    }
}
