import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A25a, the pure part: the rows of the Files
// drawer. The rules are in the doc comments of `Review/FileTree.swift`.

/// The files of `design/reference/v15-drawer-files.png`, in the byte order
/// of their paths, as `list_files` gives them.
let a25aReferenceFiles: [FileItem] = [
    FileItem(path: ".context/notes.md", state: .ignored, bytes: 120),
    FileItem(path: ".github/workflows/ci.yml", bytes: 900),
    FileItem(path: "AGENTS.md", bytes: 4_000),
    FileItem(path: "FitFight/App.swift", bytes: 2_000),
    FileItem(path: "docs/README.md", bytes: 800),
    FileItem(path: "supabase/config.toml", bytes: 300),
    FileItem(path: "web/app/api/v1/fights/[id]/standings/route.ts", state: .modified, bytes: 1_800),
    FileItem(path: "web/lib/http.ts", bytes: 700),
    FileItem(path: "web/lib/scoring/civil-day.ts", bytes: 600),
    FileItem(path: "web/lib/scoring/score-fight.test.ts", state: .modified, bytes: 2_400),
    FileItem(path: "web/lib/scoring/score-fight.ts", state: .modified, bytes: 3_100),
    FileItem(path: "web/lib/supabase/client.ts", bytes: 500),
    FileItem(path: "web/lib/types/database.ts", bytes: 9_000),
    FileItem(path: "web/package.json", bytes: 1_200),
]

/// The folders that the reference picture shows open.
let a25aReferenceExpanded: Set<String> = [
    "web", "web/app", "web/app/api", "web/app/api/v1", "web/app/api/v1/fights", "web/app/api/v1/fights/[id]",
    "web/app/api/v1/fights/[id]/standings", "web/lib", "web/lib/scoring", "web/lib/types",
]

/// A row as "<depth> <sign><name> <mark>": the sign is "v" for an open
/// folder, ">" for a closed one, "-" for a file.
private func shape(_ rows: [FileTreeRow]) -> [String] {
    rows.map { row in
        let sign = row.kind == .folder ? (row.isOpen ? "v" : ">") : "-"
        return "\(row.depth) \(sign)\(row.name) \(row.state.mark)".trimmingCharacters(in: .whitespaces)
    }
}

@Test func a25a_theTreeOfTheReference() {
    let rows = FileTree.rows(a25aReferenceFiles, expanded: a25aReferenceExpanded)
    #expect(
        shape(rows) == [
            "0 >.context", "0 >.github", "0 >FitFight", "0 >docs", "0 >supabase", "0 vweb",
            "1 vapp", "2 vapi", "3 vv1", "4 vfights", "5 v[id]", "6 vstandings", "7 -route.ts M",
            "1 vlib", "2 vscoring", "3 -civil-day.ts", "3 -score-fight.test.ts M", "3 -score-fight.ts M",
            "2 >supabase", "2 vtypes", "3 -database.ts", "2 -http.ts", "1 -package.json", "0 -AGENTS.md",
        ])
    #expect(rows.first { $0.name == "route.ts" }?.id == "web/app/api/v1/fights/[id]/standings/route.ts")
    #expect(rows.first { $0.name == "lib" } == FileTreeRow(id: "web/lib", kind: .folder, name: "lib", depth: 1, isOpen: true))
    #expect(rows.allSatisfy { $0.dir.isEmpty })
}

@Test func a25a_nothingExpandedShowsTheTopOnly() {
    let rows = FileTree.rows(a25aReferenceFiles, expanded: [])
    #expect(shape(rows) == ["0 >.context", "0 >.github", "0 >FitFight", "0 >docs", "0 >supabase", "0 >web", "0 -AGENTS.md"])
    // An open folder inside a closed one does not show.
    #expect(FileTree.rows(a25aReferenceFiles, expanded: ["web/lib"]).count == 7)
    #expect(FileTree.rows([], expanded: ["web"]).isEmpty)
}

@Test func a25a_theKindsAndTheStatesOfTheRows() {
    let items = [
        FileItem(path: "a.txt", state: .added),
        FileItem(path: "b.txt", state: .deleted),
        FileItem(path: "c.txt", state: .renamed),
        FileItem(path: "d.txt", state: .untracked),
        FileItem(path: "e.txt", state: .conflict),
        FileItem(path: "latest", kind: .link),
        FileItem(path: "vendor/lib", kind: .submodule),
        FileItem(path: ".env", state: .ignored),
        FileItem(path: "", state: .modified),
        FileItem(path: "a.txt", state: .modified),
    ]
    let rows = FileTree.rows(items, expanded: ["vendor"])
    #expect(shape(rows) == ["0 vvendor", "1 -lib", "0 -.env", "0 -a.txt A", "0 -b.txt D", "0 -c.txt R", "0 -d.txt U", "0 -e.txt !", "0 -latest"])
    #expect(rows.first { $0.id == "vendor/lib" }?.kind == .submodule)
    #expect(rows.first { $0.id == "latest" }?.kind == .link)
    #expect(rows.first { $0.id == ".env" }?.state == .ignored)
    #expect(FileState.clean.mark.isEmpty && FileState.ignored.mark.isEmpty && FileState.modified.mark == "M")
}

@Test func a25a_theOrderIsTheOrderOfTheBytes() {
    let items = ["b", "B", "a", "é", "_", "Z", "10", "9"].map { FileItem(path: $0) }
    #expect(FileTree.rows(items, expanded: []).map(\.name) == ["10", "9", "B", "Z", "_", "a", "b", "é"])
}

@Test func a25a_ancestors() {
    #expect(FileTree.ancestors(of: "web/lib/a.ts") == ["web", "web/lib"])
    #expect(FileTree.ancestors(of: "AGENTS.md").isEmpty)
    #expect(FileTree.ancestors(of: "").isEmpty)
}

@Test func a25a_theRankOfAFit() {
    let path = "web/lib/scoring/score-fight.ts"
    #expect(FileTree.rank(query: "score", path: path) == 0)
    #expect(FileTree.rank(query: "SCORE-F", path: path) == 0)
    #expect(FileTree.rank(query: "fight", path: path) == 1)
    #expect(FileTree.rank(query: "lib/sco", path: path) == 2)
    #expect(FileTree.rank(query: "sft", path: path) == 3)
    #expect(FileTree.rank(query: "s f t", path: path) == 3)
    #expect(FileTree.rank(query: "wlsf", path: path) == 4)
    #expect(FileTree.rank(query: "xyz", path: path) == nil)
    #expect(FileTree.rank(query: "tsf", path: path) == nil)
    #expect(FileTree.rank(query: "", path: path) == nil)
    #expect(FileTree.rank(query: "   ", path: path) == nil)
    #expect(FileTree.rank(query: "Agents", path: "AGENTS.md") == 0)
}

@Test func a25a_theListOfTheFilter() {
    let rows = FileTree.filtered(a25aReferenceFiles, query: "score")
    #expect(rows.map(\.id) == ["web/lib/scoring/score-fight.ts", "web/lib/scoring/score-fight.test.ts"])
    #expect(rows.first == FileTreeRow(id: "web/lib/scoring/score-fight.ts", kind: .file, name: "score-fight.ts", depth: 0, isOpen: false, state: .modified, dir: "web/lib/scoring"))
    // Rank first (the name holds "ts" as one piece: 1; the name holds "t"
    // then "s": 3; only the path does: 4), then the shorter path, then the bytes.
    #expect(
        FileTree.filtered(a25aReferenceFiles, query: "ts").map(\.id) == [
            "AGENTS.md", "web/lib/http.ts", "web/lib/types/database.ts", "web/lib/supabase/client.ts", "web/lib/scoring/civil-day.ts",
            "web/lib/scoring/score-fight.ts", "web/lib/scoring/score-fight.test.ts", "web/app/api/v1/fights/[id]/standings/route.ts",
            ".context/notes.md", "FitFight/App.swift", ".github/workflows/ci.yml",
        ])
    #expect(FileTree.filtered(a25aReferenceFiles, query: "agents").first?.dir == "")
    #expect(FileTree.filtered(a25aReferenceFiles, query: " ").isEmpty)
    #expect(FileTree.filtered(a25aReferenceFiles, query: "web").allSatisfy { $0.kind != .folder })
}

@Test func a25a_theFilterShowsAtMostItsLimit() {
    let many = (0..<500).map { FileItem(path: String(format: "src/file%03d.txt", $0)) }
    let rows = FileTree.filtered(many, query: "file")
    #expect(rows.count == FileTree.filterRows && FileTree.filterRows == 200)
    #expect(rows.first?.id == "src/file000.txt" && rows.last?.id == "src/file199.txt")
}

@Test func a25a_aLargeTreeIsFast() {
    // 200 folders of 1,000 files: FILE_LIST_MAX files.
    var items: [FileItem] = []
    items.reserveCapacity(200_000)
    for folder in 0..<200 {
        for file in 0..<1_000 {
            items.append(FileItem(path: "pkg\(folder)/sub/file\(file).rs"))
        }
    }
    let clock = ContinuousClock()
    var count = 0
    let took = clock.measure { count = FileTree.rows(items, expanded: ["pkg7", "pkg7/sub"]).count }
    #expect(count == 200 + 1 + 1_000)
    #expect(took < .seconds(5), "\(took)")
}
