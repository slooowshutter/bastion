import Foundation

/// One explicit GitHub observation. A cut page gives only a lower bound.
public struct ProjectMergeReport: Sendable {
    public let count: Int
    public let cut: Bool

    public static func repository(_ origin: String) -> String? {
        let url = origin.hasSuffix("/") ? String(origin.dropLast()) : origin
        guard let repo = GitHubOrigin.repository(url), let first = repo.first,
              first.isASCII, first.isLetter || first.isNumber else { return nil }
        return repo
    }

    static func target(
        _ project: BNProject, _ organization: BNOrganization, fromMs: UInt64, throughMs: UInt64
    ) -> BNReadProjectMerges? {
        guard project.unknownFields.data.isEmpty, organization.unknownFields.data.isEmpty,
              project.kind == .git, !project.chief, let repo = repository(project.originURL),
              BastionID.isValid(project.projectID), BranchHistory.validTime(project.createdMs),
              BastionID.isValid(organization.organizationID), BranchHistory.validTime(organization.createdMs),
              project.organizationID.utf8.elementsEqual(organization.organizationID.utf8),
              BastionID.isValid(organization.gitLoginID), BranchHistory.validTime(fromMs),
              BranchHistory.validTime(throughMs), fromMs < throughMs else { return nil }
        return .with {
            $0.projectID = project.projectID
            $0.projectCreatedMs = project.createdMs
            $0.organizationID = organization.organizationID
            $0.organizationCreatedMs = organization.createdMs
            $0.gitLoginID = organization.gitLoginID
            $0.repo = repo
            $0.fromMs = fromMs
        }
    }

    init?(_ page: BNProjectMerges, target: BNReadProjectMerges, throughMs: UInt64) {
        guard page.unknownFields.data.isEmpty, page.hasTarget, page.target.unknownFields.data.isEmpty,
              page.target == target, page.target.repo.utf8.elementsEqual(target.repo.utf8),
              page.merges.count <= Limits.prListMax, page.cut || page.merges.count < Limits.prListMax else { return nil }

        // Match checkDate's whole seconds plus fraction at the exact millisecond boundaries.
        func instant(_ ms: UInt64) -> Date {
            Date(timeIntervalSince1970: Double(ms / 1_000)).addingTimeInterval(Double(ms % 1_000) / 1_000)
        }
        let start = instant(target.fromMs)
        let end = instant(throughMs)
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .gmt
        let searchDay = calendar.startOfDay(for: start)
        var seen = Set<UInt64>()
        var matches = 0
        for row in page.merges {
            guard row.mergedAt.utf8.count <= Limits.githubTimeMaxBytes else { return nil }
            // Both bounds are in milliseconds. Keep finer digits from rounding into the next day.
            let stamp = row.mergedAt.replacing(/(\.[0-9]{3})[0-9]+Z/) { String($0.1) + "Z" }
            guard row.unknownFields.data.isEmpty, row.number > 0, seen.insert(row.number).inserted,
                  let date = BNGitState.checkDate(stamp), date >= searchDay else { return nil }
            if date >= start && date < end { matches += 1 }
        }
        count = matches
        cut = page.cut
    }
}
