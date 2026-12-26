import Foundation
import SwiftUI

/// A snapshot of associations. Never infer a dependency from matching words or an open task.
public struct ChiefImpact: Equatable, Sendable {
    public let requests: [String]
    public let tasks: [String]
    public let incomplete: Bool

    public init(_ page: BNChiefWork, itemID: String, revision: Data) {
        let linked = page.requests.filter { request in
            request.links.contains { $0.kind == .item && $0.itemID == itemID && $0.sourceRevision == revision && !$0.unavailable }
        }
        let ids = Set(linked.map(\.requestID))
        requests = linked.map(\.title)
        tasks = page.work.filter {
            $0.link.kind == .task && !ids.isDisjoint(with: $0.requestIds) && !$0.link.unavailable
        }.map(\.title)
        incomplete = page.cut || page.work.contains {
            $0.link.kind == .item && $0.link.itemID == itemID && $0.link.sourceRevision == revision && !Set($0.requestIds).isSubset(of: ids)
        }
    }

    public init(_ page: BNChiefWork, planID: String, laneID: String) {
        let work = page.work.filter {
            $0.link.kind == .task && $0.link.planID == planID && !$0.link.unavailable
                && (laneID.isEmpty || $0.link.laneID == laneID)
        }
        let ids = Set(work.flatMap(\.requestIds))
        let linked = page.requests.filter { ids.contains($0.requestID) }
        requests = linked.map(\.title)
        tasks = work.map(\.title)
        incomplete = page.cut || linked.count != ids.count
    }
}

public struct ChiefDecisionLinks: View {
    private let item: BNChiefItem
    private let session: ChiefWorkSession
    @State private var impact: ChiefImpact?
    @State private var reading = false
    @State private var failure = false

    public init(item: BNChiefItem, session: ChiefWorkSession) {
        self.item = item
        self.session = session
    }

    public var body: some View {
        VStack(alignment: .leading) {
            Button("Check related requests", systemImage: "link") {
                reading = true
                failure = false
                impact = nil
            }
            .disabled(reading)
            if let impact {
                ChiefImpactSummary(impact: impact)
            } else if failure {
                Text("Couldn’t verify the linked requests.").font(.caption)
            }
        }
        .task(id: reading) {
            guard reading else { return }
            defer { reading = false }
            do {
                guard let generation = await session.ready(), let current = session.current?.chief.item(item.itemID),
                      CheckedChiefAnswer.matches(current, item) else { throw ConnectionError.stopped }
                let page = try await session.read(.with { $0.threadID = item.threadID }, generation: generation)
                guard let shown = session.current?.chief.item(item.itemID), CheckedChiefAnswer.matches(shown, item)
                else { throw ConnectionError.stopped }
                impact = ChiefImpact(page, itemID: item.itemID, revision: try ChiefLinkChoice.revision(item))
            } catch {
                failure = true
            }
        }
        .onChange(of: item) { impact = nil; failure = false; reading = false }
    }
}

private struct ChiefImpactSummary: View {
    let impact: ChiefImpact

    var body: some View {
        if impact.requests.isEmpty {
            Text("No linked requests in this conversation.").font(.caption)
        } else {
            Text("Related requests").font(.subheadline.bold())
            ForEach(Array(impact.requests.enumerated()), id: \.offset) { _, title in Text(verbatim: title) }
        }
        if !impact.tasks.isEmpty {
            Text("Linked tasks").font(.subheadline.bold())
            ForEach(Array(impact.tasks.enumerated()), id: \.offset) { _, title in Text(verbatim: title) }
        }
        if impact.incomplete {
            Text("Some links are missing or belong to another conversation.").foregroundStyle(.orange)
        }
    }
}

/// A stop stays available even if the optional history read fails.
public struct ChiefStopReview: View {
    private let session: ChiefWorkSession
    private let plan: BNPlan
    private let laneID: String
    private let stop: () -> Void
    private let close: () -> Void
    @State private var impact: ChiefImpact?
    @State private var failure = false
    @State private var sent = false

    public init(session: ChiefWorkSession, plan: BNPlan, laneID: String, stop: @escaping () -> Void, close: @escaping () -> Void) {
        self.session = session
        self.plan = plan
        self.laneID = laneID
        self.stop = stop
        self.close = close
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(laneID.isEmpty ? "Stop the plan?" : "Stop this lane?").font(.title2.bold())
                Text(verbatim: plan.lanes.first { $0.laneID == laneID }?.title ?? plan.title).bold()
                Text("Running work will be interrupted for every linked request. The workspaces stay.")
                if let impact {
                    ChiefImpactSummary(impact: impact)
                } else if failure {
                    Text("Related requests could not be verified.").foregroundStyle(.orange)
                } else {
                    ProgressView("Checking related work…")
                }
                HStack {
                    Button("Cancel", action: close)
                    Button(laneID.isEmpty ? "Stop the plan" : "Stop the lane", role: .destructive) {
                        guard !sent, session.current?.chief.plan(plan.planID) == plan else { close(); return }
                        sent = true
                        stop()
                    }
                    .disabled(sent || (impact == nil && !failure))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .task(id: session.id) {
            do {
                guard let generation = await session.ready() else { throw ConnectionError.stopped }
                let page = try await session.read(.with { $0.threadID = plan.threadID }, generation: generation)
                impact = ChiefImpact(page, planID: plan.planID, laneID: laneID)
            } catch {
                failure = true
            }
        }
    }
}
