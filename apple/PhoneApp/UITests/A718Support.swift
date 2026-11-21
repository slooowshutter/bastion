import CoreText
import UIKit
import XCTest

/// What the UI tests of card A718 share: the values that a script of
/// `tests/p7/` hands over (`TEST_RUNNER_<NAME>`, read here as `<NAME>`), the
/// marks that a test and its script give each other in a folder of the Mac
/// (`SYNC`), and waits that end on a condition, with a message that names
/// what did not come.
@MainActor
enum Sim {
    static let bundleID = "com.marclamy.bastion"
    static let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// A value of the script, or `fallback`.
    static func value(_ name: String, _ fallback: String = "") -> String {
        ProcessInfo.processInfo.environment[name] ?? fallback
    }

    /// A value the test cannot run without.
    static func required(_ name: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        let found = value(name)
        if found.isEmpty { XCTFail("needs \(name): run this test from a script of tests/p7/", file: file, line: line) }
        return found
    }

    /// The element with the identifier `id`, of any type.
    static func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Waits for `id` and gives it, or fails with what was not found.
    @discardableResult
    static func wait(
        _ app: XCUIApplication, _ id: String, _ timeout: TimeInterval = 20, _ what: String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) -> XCUIElement {
        let found = element(app, id)
        if !found.waitForExistence(timeout: timeout) {
            failed(app, id)
            XCTFail("no element \(id) within \(Int(timeout)) s \(what)", file: file, line: line)
        }
        return found
    }

    /// Waits until `condition` holds, polled by XCTest, or fails with `what`.
    static func until(
        _ timeout: TimeInterval, _ what: String, file: StaticString = #filePath, line: UInt = #line,
        _ condition: @escaping () -> Bool
    ) {
        // At once first: XCTest looks again only after a second, and a state
        // that lasts a few seconds (a turn that runs) may be gone by then.
        if condition() { return }
        let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        if XCTWaiter().wait(for: [expectation], timeout: timeout) != .completed {
            failed(XCUIApplication(bundleIdentifier: bundleID), String(what.prefix(40)).replacingOccurrences(of: " ", with: "-"))
            XCTFail("\(what) within \(Int(timeout)) s", file: file, line: line)
        }
    }

    /// Fails when `condition` holds at any moment of the next `seconds`.
    static func never(
        _ seconds: TimeInterval, _ what: String, file: StaticString = #filePath, line: UInt = #line, _ condition: @escaping () -> Bool
    ) {
        let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition() } }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        expectation.isInverted = true
        if XCTWaiter().wait(for: [expectation], timeout: seconds) != .completed {
            failed(XCUIApplication(bundleIdentifier: bundleID), "never")
            XCTFail(what, file: file, line: line)
        }
    }

    /// Runs `body` without XCTest's wait for an idle app before and after
    /// each event. A terminal that takes keys blinks its caret (an endless
    /// animation, as decided), so every event while the keyboard is up would
    /// first wait a minute for an idle that never comes. The waits of the
    /// tests are their own (`wait`, `until`), so nothing else is lost. XCTest
    /// has this only as a private option of the application; without it the
    /// body runs as usual, only slower.
    static func withoutIdleWaits(_ app: XCUIApplication, _ body: () -> Void) {
        let key = "currentInteractionOptions"
        let can = app.responds(to: NSSelectorFromString("setCurrentInteractionOptions:"))
        // Skip the pre-event and the post-event quiescence (1 | 2).
        if can { app.setValue(3, forKey: key) }
        body()
        if can { app.setValue(0, forKey: key) }
    }

    /// The size that a terminal view says (`"<cols> columns, <rows> rows. …"`), as "<cols>x<rows>".
    static func terminalSize(_ view: XCUIElement) -> String? {
        guard let value = view.value as? String,
            let match = value.range(of: #"^\d+ columns, \d+ rows"#, options: .regularExpression)
        else { return nil }
        let numbers = value[match].split(whereSeparator: { !$0.isNumber })
        return numbers.count == 2 ? "\(numbers[0])x\(numbers[1])" : nil
    }

    /// The size that "Fit to this phone" must give for the terminal view
    /// `view` (CONTRACTS-7.md 11.3), worked out here from the frame of the
    /// view above the keyboard and the monospaced font of the system at
    /// `PHONE_TERMINAL_FIT_FONT` (11) points: the width over the advance of
    /// "M", the height over the line height, both rounded down.
    static func expectedFit(_ view: XCUIElement, _ app: XCUIApplication) -> (cols: Int, rows: Int) {
        let font = UIFont.monospacedSystemFont(ofSize: 11, weight: .regular) as CTFont
        var letter: UniChar = 0x4d
        var glyph = CGGlyph()
        var advance = CGSize.zero
        if CTFontGetGlyphsForCharacters(font, &letter, &glyph, 1) {
            CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
        }
        let line = max(1, (CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)).rounded(.up))
        let keyboard = app.keyboards.firstMatch
        let bottom = keyboard.exists ? min(view.frame.maxY, keyboard.frame.minY) : view.frame.maxY
        let cols = advance.width > 0 ? Int((view.frame.width / advance.width).rounded(.down)) : 0
        return (cols, Int(((bottom - view.frame.minY) / line).rounded(.down)))
    }

    /// True when `size` ("<cols>x<rows>") is the fit of `expected`, within one.
    static func isFit(_ size: String?, _ expected: (cols: Int, rows: Int)) -> Bool {
        guard let parts = size?.split(separator: "x").compactMap({ Int($0) }), parts.count == 2 else { return false }
        return abs(parts[0] - expected.cols) <= 1 && abs(parts[1] - expected.rows) <= 1
    }

    /// Waits until the label of `id` holds `text`.
    static func label(
        _ app: XCUIApplication, _ id: String, holds text: String, _ timeout: TimeInterval = 30,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        until(timeout, "no \(id) with \"\(text)\" (last: \"\(element(app, id).exists ? element(app, id).label : "none")\")", file: file, line: line) {
            let found = element(app, id)
            // The app joins the parts of a code with non-breaking hyphens.
            return found.exists && found.label.replacingOccurrences(of: "\u{2011}", with: "-").contains(text)
        }
    }

    /// What the phone showed when `what` was not found: a picture and the
    /// tree of elements, in the SYNC folder of the script.
    static func failed(_ app: XCUIApplication, _ what: String) {
        guard let folder = syncFolder else { return }
        let name = "failed-\(what)"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
        try? Data(app.debugDescription.utf8).write(to: folder.appendingPathComponent("\(name).txt"))
    }

    // MARK: Marks between a test and its script

    private static var syncFolder: URL? {
        let path = value("SYNC")
        return path.isEmpty ? nil : URL(fileURLWithPath: path)
    }

    /// Tells the script that `name` happened, with `text`.
    static func mark(_ name: String, _ text: String = "") {
        guard let folder = syncFolder else { return }
        let url = folder.appendingPathComponent(name)
        do {
            try Data(text.utf8).write(to: url)
        } catch {
            XCTFail("the mark \(name) could not be written: \(error)")
        }
    }

    /// Waits for the mark `name` of the script and gives its text.
    @discardableResult
    static func waitMark(_ name: String, _ timeout: TimeInterval = 120, file: StaticString = #filePath, line: UInt = #line) -> String {
        guard let folder = syncFolder else {
            XCTFail("no SYNC folder to wait for \(name)", file: file, line: line)
            return ""
        }
        let url = folder.appendingPathComponent(name)
        until(timeout, "the script gave no mark \(name)", file: file, line: line) { FileManager.default.fileExists(atPath: url.path) }
        return (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    // MARK: The phone

    /// Saves a picture of the whole screen as `<SHOTS>/<name>.png`.
    static func shot(_ name: String) {
        let folder = value("SHOTS")
        guard !folder.isEmpty else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
        do {
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
        } catch {
            XCTFail("the picture \(name) could not be written: \(error)")
        }
    }

    /// Taps a button of a dialog of the simulated phone (the "Open" of a
    /// link, the permission of notifications) when it shows within `timeout`.
    @discardableResult
    static func tapAlert(_ titles: [String], _ timeout: TimeInterval) -> Bool {
        let shown: () -> XCUIElement? = {
            titles.lazy.map { springboard.alerts.buttons[$0] }.first { $0.exists }
                ?? titles.lazy.map { springboard.buttons[$0] }.first { $0.exists && $0.isHittable }
        }
        let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { shown() != nil } }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        guard XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed, let button = shown() else { return false }
        button.tap()
        return true
    }

    /// The app, launched with `arguments`, its first screen shown.
    static func launch(_ arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }
}
