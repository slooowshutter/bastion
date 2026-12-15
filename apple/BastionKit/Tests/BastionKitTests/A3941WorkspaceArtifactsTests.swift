import SwiftUI
import Testing

@testable import BastionKit

@MainActor private final class A3941Pages {
    let light = RGB(red: 245, green: 245, blue: 245)
    let dark = RGB(red: 22, green: 22, blue: 22)
    let paths = ["résumé.html", "second.html"].map { WorkspaceArtifact.directory + $0 }
    var reads = [String]()
    var lists = 0
    var current = true
    var pending: CheckedContinuation<WorkspaceArtifact, Never>?

    func list() -> WorkspaceArtifact.Listing {
        lists += 1
        return .init(paths: paths, incomplete: false)
    }

    func page(_ path: String, body: String = "") throws -> WorkspaceArtifact {
        let html = """
            <title>Same title</title><style>
            body { background: lime }
            :root[style*="color-scheme:dark"] body { background: blue }
            </style><body>\(body)<script>document.body.style.background='red'</script>
            <link rel="stylesheet" href="data:text/css,body%7Bbackground:red!important%7D">
            """
        var file = BNFileContent()
        file.path = path
        file.text = true
        file.data = Data(html.utf8)
        file.bytes = UInt64(file.data.count)
        file.revision = KeyProofs.fingerprint(file.data)
        return try WorkspaceArtifact(file, expectedPath: path)
    }

    func rendered(_ reader: WorkspaceArtifactReader) async throws -> (WorkspaceArtifact, [UInt8]) {
        while let task = reader.task { await task.value }
        let result: (WorkspaceArtifact, CGImage)?
        if case .ready(let page, let image?) = reader.phase { result = (page, image) } else { result = nil }
        let (page, image) = try #require(result)
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let data = try #require(context.makeImage()?.dataProvider?.data)
        return (page, Array((data as Data).prefix(4)))
    }
}

@MainActor @Test func a3941_onlyAnExplicitByteExactSelectionReadsAndThemeChangesStayLocal() async throws {
    let pages = A3941Pages()
    let reader = WorkspaceArtifactReader(window: pages.light, list: { pages.list() }, read: { path in
        pages.reads.append(path)
        return try pages.page(path)
    }, current: { pages.current })
    reader.load()
    await reader.task?.value
    reader.select(0, path: pages.paths[0].decomposedStringWithCanonicalMapping)
    reader.select(0, path: pages.paths[1])
    #expect(pages.reads.isEmpty && reader.path == nil)
    reader.select(0, path: pages.paths[0])
    let (page, green) = try await pages.rendered(reader)
    #expect(page.path == pages.paths[0] && green[0] < 30 && green[1] > 230)
    reader.update(window: pages.dark)
    let (same, blue) = try await pages.rendered(reader)
    #expect(same.revision == page.revision && blue[0] < 30 && blue[2] > 230)
    #expect(pages.reads == [pages.paths[0]])
    reader.back()
    reader.select(1, path: pages.paths[1])
    let (second, _) = try await pages.rendered(reader)
    #expect(second.path == pages.paths[1] && second.html == page.html)
    #expect(pages.reads == pages.paths && pages.lists == 1)
    reader.dismiss()
    #expect(!reader.active && reader.listing == nil && reader.path == nil && reader.task == nil)
}

@MainActor @Test func a3941_retryNeverFallsBackToAnotherPathAndCoverRetiresTheVisit() async throws {
    let pages = A3941Pages()
    let reader = WorkspaceArtifactReader(window: pages.light, list: {
        let list = pages.list()
        if pages.lists == 1 { throw CancellationError() }
        return pages.lists == 2 ? .init(paths: [], incomplete: true) : list
    }, read: { path in
        pages.reads.append(path)
        if pages.reads.count == 1 { return try pages.page(pages.paths[1]) }
        pages.current = false
        return try pages.page(path)
    }, current: { pages.current })
    reader.load()
    await reader.task?.value
    if case .failed = reader.phase {} else { Issue.record("The failed list was not reported") }
    reader.retry()
    await reader.task?.value
    #expect(reader.listing?.incomplete == true && reader.listing?.paths.isEmpty == true)
    reader.load()
    await reader.task?.value
    reader.select(0, path: pages.paths[0])
    await reader.task?.value
    if case .failed = reader.phase {} else { Issue.record("A different page was accepted") }
    reader.retry()
    await reader.task?.value
    pages.current = true
    reader.load()
    #expect(!reader.active && reader.listing == nil && reader.path == nil && reader.task == nil)
    #expect(pages.reads == [pages.paths[0], pages.paths[0]] && pages.lists == 3)
}

@MainActor @Test func a3941_backAndReselectRejectAnOlderResultEvenAtTheSamePath() async throws {
    let pages = A3941Pages()
    let started = AsyncStream<Void>.makeStream()
    var events = started.stream.makeAsyncIterator()
    let reader = WorkspaceArtifactReader(window: pages.dark, list: { pages.list() }, read: { path in
        pages.reads.append(path)
        if pages.reads.count == 1 {
            return await withCheckedContinuation { pages.pending = $0; started.continuation.yield(()) }
        }
        return try pages.page(path, body: "Second")
    }, current: { pages.current })
    reader.load()
    await reader.task?.value
    let path = pages.paths[0]
    reader.select(0, path: path)
    let task = try #require(reader.task)
    _ = await events.next()
    reader.back()
    #expect(task.isCancelled && reader.path == nil)
    reader.select(0, path: path)
    pages.pending?.resume(returning: try pages.page(path, body: "First"))
    await task.value
    let (page, _) = try await pages.rendered(reader)
    #expect(page.html.contains("Second") && !page.html.contains("First"))
    #expect(pages.reads == [path, path] && pages.lists == 1)
}

@MainActor @Test func a3941_sharedViewerFitsLargeTextAndBothWindowSchemes() throws {
    let pages = A3941Pages()
    for (width, color) in [(CGFloat(280), pages.dark), (CGFloat(780), pages.light)] {
        let content = WorkspaceArtifactsView(workspaceName: "Daily review", window: color,
            list: { pages.list() }, read: { path in
                Issue.record("Rendering the list read a page")
                return try pages.page(path)
            }, current: { true }, close: {})
            .frame(width: width, height: 480).environment(\.dynamicTypeSize, .accessibility2)
        let image = try #require(ImageRenderer(content: content).cgImage)
        #expect(image.width == Int(width) && image.height == 480)
    }
}
