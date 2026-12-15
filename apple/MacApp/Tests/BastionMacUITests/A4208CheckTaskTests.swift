import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a4208_taskMarksRedrawInPlaceWithTheCurrentStatusAndDuration() async throws {
    try await a2206Layout(.classic) {
        let link = "https://example.test/build"
        var model = ChecksDrawerModel()
        model.checks = [CheckInfo(name: "Build", state: .passed, url: link),
                        CheckInfo(name: "Lint", state: .skipped),
                        CheckInfo(name: "Deploy", state: .cancelled, url: "http://example.test/deploy")]
        model.checks[0].duration = "41s"
        let view = ChecksDrawerView(model: model)
        var actions: [ChecksDrawerAction] = []
        view.onAction = { actions.append($0) }
        let size = NSSize(width: 350, height: 190)
        let window = host(view, size: size)
        defer { window.close() }
        #expect(!window.isVisible)
        let row = try #require(find(view, ChecksID.row("Build")))
        let mark = try #require(find(view, ChecksID.mark("Build")))
        let box = topFrame(mark, in: view)
        let inside = NSPoint(x: box.midX, y: box.minY + 2)
        let accent = Theme.style.accent.color()
        let classic = try Snapshotter.png(of: view, size: size)
        #expect(!close(Snapshotter.color(in: classic, at: inside), accent))

        AppearanceSettings.current.layout = .notion
        let notion = try Snapshotter.png(of: view, size: size)
        #expect(close(Snapshotter.color(in: notion, at: inside), accent, tolerance: 12))
        #expect(find(view, ChecksID.mark("Build")) === mark)
        #expect(row.accessibilityLabel() == "Build, Passed, 41s" && mark.accessibilityLabel() == "passed")
        for (name, state) in [("Lint", "skipped"), ("Deploy", "cancelled")] {
            let dash = try #require(find(view, ChecksID.mark(name)))
            let frame = topFrame(dash, in: view)
            let center = NSPoint(x: frame.midX, y: frame.midY)
            #expect(close(Snapshotter.color(in: notion, at: center), Theme.Color.soft, tolerance: 12))
            #expect(dash.accessibilityLabel() == state && text(view, ChecksID.word(name)) == state)
            #expect(!press(view, ChecksID.row(name)))
        }

        model.checks[0].state = .failed
        model.checks[0].duration = "1m 12s"
        view.model = model
        let failed = try Snapshotter.png(of: view, size: size)
        #expect(close(Snapshotter.color(in: failed, at: inside), NotionTone.red.dot.rgb.color(), tolerance: 12))
        #expect(row.accessibilityLabel() == "Build, Failed, 1m 12s" && mark.accessibilityLabel() == "failed")
        #expect(text(view, ChecksID.word("Build")) == "1m 12s")
        AppearanceSettings.current.layout = .classic
        let restored = try Snapshotter.png(of: view, size: size)
        #expect(!close(Snapshotter.color(in: restored, at: inside), NotionTone.red.dot.rgb.color()))
        #expect(find(view, ChecksID.row("Build")) === row && actions.isEmpty)
        #expect(press(view, ChecksID.row("Build")) && actions == [.openURL(link)])
    }
}

@MainActor @Test func a4208_unfinishedAndUnknownChecksNeverGetATickAndRespectMotion() async throws {
    try await a2206Layout(.notion) {
        AppearanceSettings.current.motion = .less
        var model = ChecksDrawerModel()
        model.checks = [BNCheckState.pending, .unspecified, .UNRECOGNIZED(99)].enumerated().map { index, state in
            CheckInfo(BNCheck.with { $0.name = "Job \(index)"; $0.state = state })
        }
        let view = ChecksDrawerView(model: model)
        let window = host(view, size: NSSize(width: 320, height: 150))
        defer { window.close() }
        @MainActor func head(_ mark: NSView) -> CAShapeLayer? {
            (mark.layer?.sublayers ?? []).flatMap { $0.sublayers ?? [] }
                .compactMap { $0 as? CAShapeLayer }.first { $0.strokeEnd < 1 }
        }
        for check in model.checks {
            let mark = try #require(find(view, ChecksID.mark(check.name)))
            let arc = try #require(head(mark))
            #expect(arc.animation(forKey: "turn") == nil)
            #expect(arc.bounds.width == Theme.Review.checkIcon)
            #expect(mark.accessibilityLabel() == "running")
        }
        let mark = try #require(find(view, ChecksID.mark("Job 0")))
        AppearanceSettings.current.motion = .full
        model.checks[0].duration = "8s"
        view.model = model
        view.layoutSubtreeIfNeeded()
        #expect(head(mark)?.animation(forKey: "turn")?.duration == NotionMetrics.spinnerTurn)
        #expect(text(view, ChecksID.word("Job 0")) == "running, 8s")
        model.checks[0].state = .passed
        view.model = model
        #expect(head(mark) == nil && mark.accessibilityLabel() == "passed")
    }
}

@MainActor @Test func a4208_layoutAndLiveUpdatesKeepScrollAndRetireChangedTargets() async throws {
    try await a2206Layout(.classic) {
        var model = ChecksDrawerModel()
        model.checks = (0..<20).map { CheckInfo(name: "Job \($0)", state: .pending, url: "https://example.test/\($0)") }
        model.note = "GitHub did not answer"
        let view = ChecksDrawerView(model: model)
        let window = host(view, size: NSSize(width: 330, height: 180))
        defer { window.close() }
        var actions: [ChecksDrawerAction] = []
        view.onAction = { actions.append($0) }
        let scroll = try #require(view.subviews.compactMap { $0 as? NSScrollView }.first)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 4 * Theme.Review.checkRowHeight))
        let offset = scroll.contentView.bounds.origin
        #expect(offset.y > 0)
        let row = try #require(find(view, ChecksID.row("Job 5")) as? NSControl)
        AppearanceSettings.current.layout = .notion
        model.checks[5].state = .failed
        view.model = model
        view.layoutSubtreeIfNeeded()
        #expect(scroll.contentView.bounds.origin == offset)
        #expect(text(view, ChecksID.note) == model.note)
        #expect(find(view, ChecksID.row("Job 5")) === row && row.toolTip == "Failed")

        model.checks[5].url = ""
        view.model = model
        view.layoutSubtreeIfNeeded()
        row.performClick(nil)
        #expect(!press(view, ChecksID.row("Job 5")) && actions.isEmpty)
    }
}
