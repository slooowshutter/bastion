import XCTest

/// Card A1803 (CONTRACTS-18.md 7) in fixture mode: the posts of X with the
/// ideas, the sync line and the filter, a post with photos and the viewer, a
/// post with a video, a long post that quotes another, Build it from a post to
/// a new workspace, and the Asks page that opens a workspace. No script is
/// needed: `xcodebuild test ... -only-testing:
/// BastionPhoneUITests/A1803XSimTests`. With `TEST_RUNNER_SHOTS=<folder>` it
/// leaves a picture of each step there.
@MainActor
final class A1803XSimTests: XCTestCase {
    private let sam = "post.2124171199002345472"
    private let lena = "post.2124118306529101824"
    private let clara = "post.2123790123488317440"
    private let mara = "post.2123877010265882624"

    override func setUp() async throws {
        continueAfterFailure = false
    }

    /// Swipes the list up until `element` can be tapped.
    private func reach(_ app: XCUIApplication, _ element: XCUIElement, _ what: String) {
        for _ in 0..<12 where !element.isHittable {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.isHittable, "\(what) cannot be reached")
    }

    /// Moves the list up by `points`, with no throw after the finger lifts.
    private func scroll(_ app: XCUIApplication, by points: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        let end = start.withOffset(CGVector(dx: 0, dy: -points))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// Lets the pictures of a screen come from the fixture host.
    private func settle() {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
    }

    func test_a1803_simPostsBuildItAndAsks() {
        let app = Sim.launch(["--fixture"])
        Sim.wait(app, "screen.workspaces", 30)
        Sim.wait(app, "tab.ideas").tap()
        Sim.wait(app, "screen.ideas", 10)

        // The posts of the host with the ideas, and the line of the sync: the
        // connection's sync brought three, the tab coming forward found none.
        Sim.wait(app, sam, 30, "(the posts of the fixture host)")
        Sim.until(30, "the line of the sync") {
            let line = Sim.element(app, "ideas.xLine").label
            return line.contains("3 new posts") || line.contains("Up to date")
        }
        // The filter at the top, under the head.
        scroll(app, by: 215)
        settle()
        Sim.shot("a1803-list")

        // X alone.
        Sim.wait(app, "ideas.filter.x").tap()
        Sim.wait(app, "ideas.folders", 10)
        settle()
        Sim.shot("a1803-list-x")
        app.swipeDown(velocity: .fast)
        Sim.wait(app, "ideas.filter.all").tap()

        // A post with four photos, then one full screen.
        let photos = Sim.element(app, clara)
        reach(app, photos, "the post with photos")
        photos.tap()
        Sim.wait(app, "screen.xPost", 10)
        Sim.wait(app, "xPost.photo.3", 10)
        settle()
        Sim.shot("a1803-post-photos")
        Sim.element(app, "xPost.photo.1").tap()
        Sim.wait(app, "screen.photo", 10)
        XCTAssertEqual(Sim.wait(app, "photo.count").label, "2 of 4")
        settle()
        Sim.shot("a1803-photo-viewer")
        Sim.element(app, "photo.close").tap()
        Sim.wait(app, "screen.xPost", 10)
        Sim.wait(app, "back").tap()

        // A post with a video.
        app.swipeDown(velocity: .fast)
        let video = Sim.element(app, lena)
        reach(app, video, "the post with a video")
        video.tap()
        Sim.wait(app, "xPost.video.0", 10)
        settle()
        Sim.shot("a1803-post-video")

        // Build it from that post: the sheet, then "Started in <project>".
        Sim.wait(app, "xPost.build").tap()
        Sim.wait(app, "sheet.build", 10)
        settle()
        Sim.shot("a1803-build-it")
        let note = Sim.wait(app, "build.note")
        note.tap()
        note.typeText("A second agent reviews each diff before the merge, as in this post.")
        Sim.shot("a1803-build-it-note")
        // Start sits above the keyboard.
        Sim.wait(app, "build.start").tap()
        Sim.wait(app, "build.started", 20, "(Started in <project>)")
        Sim.shot("a1803-build-started")

        // The link of the note: the Asks page, the new ask first.
        Sim.element(app, "build.started.asks").tap()
        Sim.wait(app, "ideas.asks", 10)
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'ask.'")).firstMatch
        Sim.until(20, "the new ask is listed") { first.exists && first.label.contains("@lenaortiz_dev") }
        // The switch at the top, under the head.
        scroll(app, by: 150)
        settle()
        Sim.shot("a1803-asks")

        // A long post that quotes another.
        Sim.wait(app, "ideas.page.ideas").tap()
        let long = Sim.element(app, mara)
        reach(app, long, "the long post")
        long.tap()
        Sim.wait(app, "xPost.text", 10)
        settle()
        Sim.shot("a1803-post-long")
        let quoted = Sim.element(app, "xPost.quoted")
        reach(app, quoted, "the quoted post")
        app.swipeUp(velocity: .slow)
        settle()
        Sim.shot("a1803-post-quoted")
        Sim.wait(app, "back").tap()

        // A started ask opens its workspace.
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        Sim.wait(app, "ideas.page.asks").tap()
        let started = Sim.element(app, "ask.9f1d2c3b-4a5e-4f60-8a7b-1c2d3e4f5a02")
        reach(app, started, "a started ask")
        started.tap()
        Sim.wait(app, "screen.chat", 20, "(the workspace of the ask)")
    }
}
