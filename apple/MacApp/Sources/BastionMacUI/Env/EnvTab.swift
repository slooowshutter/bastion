import AppKit
import BastionKit

// Card A1301. The tab of an env file (the web's `FilePanel` for an env file, v11-graphite-dock.tsx 815 to 852):
// the file's own editor, and over its code the Organized page (`EnvView`), with the switch "Organized | Raw" in
// the path line where the hint of ⌘-click stands for other files. Raw is this same editor: its path line, its Save,
// its notices and its foot stay in both modes. A new key goes into the editor's text and is saved as the editor
// saves (its `.save` action: `write_file` with the revision that was read). The editor is never changed: the tab
// finds its parts by their identifiers (`EditorID`), as the review does for a workspace that moves (card A945c).

/// The choice of the switch (the web's `useEnvMode`, v11-env.tsx 28 to 39).
enum EnvMode: String {
    case organized, raw
}

@MainActor
final class EnvTab: NSView {
    /// Where the owner's pick of the switch is kept for the next env file: the app's defaults, in memory for a
    /// fixture or a test (`SettingsDefaults`). A jump to a line is not a pick.
    static var store: UserDefaults = SettingsDefaults.app()
    static let modeKey = "env.view"
    /// Only this tab's latest jump may wait for its first read and layout.
    private var pendingLine: Int?

    let editor: EditorView
    let path: String
    let page = EnvView()
    let modeSwitch = EnvSegmented(
        label: "Show the file", value: EnvMode.organized.rawValue,
        options: [(EnvMode.organized.rawValue, "Organized", EnvID.organized), (EnvMode.raw.rawValue, "Raw", EnvID.raw)])
    private weak var review: ReviewController?
    private(set) var mode: EnvMode
    /// The template and its text, once read.
    private(set) var template: (path: String, text: String)?
    private var observations: [NSKeyValueObservation] = []
    private var code: CodeView?
    private var hint: NSView?
    private var pathLabel: NSView?
    private var saveButton: NSView?
    private var closeButton: NSView?

    init(editor: EditorView, path: String, review: ReviewController?) {
        self.editor = editor
        self.path = path
        self.review = review
        mode = EnvMode(rawValue: Self.store.string(forKey: Self.modeKey) ?? "") ?? .organized
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(EnvID.tab)
        addSubview(editor)
        page.isHidden = true
        addSubview(page)
        modeSwitch.select(mode.rawValue)
        modeSwitch.isHidden = true
        modeSwitch.onChange = { [weak self] id in self?.choose(EnvMode(rawValue: id) ?? .organized) }
        addSubview(modeSwitch)
        page.onLine = { [weak self] row in self?.showLine(row) }
        page.onAdd = { [weak self] text, _ in self?.write(text) }

        code = find(EditorID.code) as? CodeView
        hint = find(EditorID.hint)
        pathLabel = find(EditorID.path)
        saveButton = find(EditorID.save)
        closeButton = find(EditorID.close)
        // The editor places its code at each of its layouts, after its path line and its buttons: the page and
        // the switch follow it then, and read the editor's state.
        if let code {
            // The gutter's last number may stand past the code, over the foot: the code keeps to its frame.
            code.clipsToBounds = true
            observations.append(code.observe(\.frame) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } })
        }
        // The web shows the switch in place of the hint of ⌘-click, for an env file in both modes.
        if let hint {
            hint.isHidden = true
            observations.append(hint.observe(\.isHidden) { label, _ in MainActor.assumeIsolated { if !label.isHidden { label.isHidden = true } } })
        }
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: nil)
        readTemplate()
        sync()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override var isFlipped: Bool { true }

    private func find(_ id: String) -> NSView? {
        func search(_ view: NSView) -> NSView? {
            if view.identifier?.rawValue == id { return view }
            for child in view.subviews {
                if let hit = search(child) { return hit }
            }
            return nil
        }
        // The code's own parts first: the halves of a conflict hold code views too.
        return search(editor)
    }

    /// The text view of the file's code (not of a conflict's halves).
    private var codeTextView: NSTextView? {
        guard let code else { return nil }
        func search(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.identifier?.rawValue == CodeViewID.text { return text }
            for child in view.subviews {
                if let hit = search(child) { return hit }
            }
            return nil
        }
        return search(code)
    }

    // MARK: - The state of the editor

    /// The page over the code while Organized is in front and the file shows as text; the switch in the path line
    /// while the file is not binary (the web: `isEnvFile(path) && binary === undefined`).
    private func sync() {
        guard let code else { return }
        let model = editor.model
        let document = model.document
        let binary = document?.readOnly == .binary
        modeSwitch.isHidden = document == nil || binary
        // A conflict hides the code: the editor's two texts show, and the owner chooses there.
        let shows = mode == .organized && document != nil && !binary && !code.isHidden
        if shows, let textView = codeTextView, window?.firstResponder === textView {
            // The keyboard never types into a text that the page covers.
            window?.makeFirstResponder(nil)
        }
        page.isHidden = !shows
        // Covered, the file's text is no more read out by assistive apps than it shows: its values stay masked.
        codeTextView?.setAccessibilityElement(!shows)
        page.frame = code.convert(code.bounds, to: self)
        placeSwitch()
        if !model.error.isEmpty || model.deleted || model.conflict != nil || model.diskChanged || binary || mode != .organized {
            pendingLine = nil
        }
        guard shows, let document else { return }
        let editable = document.readOnly == nil && (codeTextView?.isEditable ?? false)
        page.update(
            EnvPage(
                path: path, text: editor.text, templatePath: template?.path, templateText: template?.text ?? "", editable: editable,
                canWrite: editable && !model.isSaving && model.conflict == nil))
        guard let line = pendingLine, !page.bounds.isEmpty else { return }
        pendingLine = nil
        guard review?.showingEnv(self) == true, !isHiddenOrHasHiddenAncestor, window != nil,
              document.path.utf8.elementsEqual(path.utf8) else { return }
        page.flash(line: line)
    }

    /// External jumps stay in Organized. A click on a row's number still goes to Raw.
    func jump(to line: Int?) {
        page.stopFlash()
        pendingLine = line
        guard line != nil else { return }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    /// The switch at the right of the path line, before "Save" or the close button; the path ends before it.
    private func placeSwitch() {
        let size = modeSwitch.wantedSize
        let anchor = [saveButton, closeButton].compactMap { $0 }.first { !$0.isHidden && $0.frame.width > 0 }
        let right = anchor.map { $0.convert($0.bounds, to: self).minX - EnvLook.switchGap } ?? bounds.width - EnvLook.barRight
        let frame = NSRect(x: right - size.width, y: ((Theme.Code.headHeight - size.height) / 2).rounded(), width: size.width, height: size.height)
        modeSwitch.frame = frame
        guard !modeSwitch.isHidden, let pathLabel, let host = pathLabel.superview else { return }
        let limit = convert(frame, to: host).minX - CodeLook.hintGap
        let current = pathLabel.frame
        if current.maxX > limit { pathLabel.frame.size.width = max(0, limit - current.minX) }
    }

    override func layout() {
        super.layout()
        editor.frame = bounds
        // The editor places its code now: the page goes over it (`sync`, by the code's frame).
        editor.layoutSubtreeIfNeeded()
        sync()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        editor.frame = bounds
    }

    // MARK: - The switch

    /// The owner's pick: kept for the next env file.
    private func choose(_ next: EnvMode) {
        Self.store.set(next.rawValue, forKey: Self.modeKey)
        show(next)
    }

    /// Shows `next` for this tab only (a jump to a line).
    private func show(_ next: EnvMode) {
        if next == .raw { jump(to: nil) }
        mode = next
        modeSwitch.select(next.rawValue)
        sync()
    }

    /// A click on a line number: Raw at that line, the keyboard in the text; a missing key opens its template at
    /// its line there.
    private func showLine(_ row: EnvRow) {
        guard let review, review.showingEnv(self), mode == .organized, page.rowViews.contains(where: { $0.row == row }) else { return }
        if row.missing, let template {
            review.openFile(template.path, line: row.line)
            return
        }
        show(.raw)
        editor.show(line: row.line)
        _ = editor.takeKeyboard()
    }

    // MARK: - Writing

    /// The file's new text (its text as the editor holds it, and the one new line): put into the editor's text
    /// as one change that the owner can undo in Raw, then saved as the editor's Save does.
    private func write(_ text: String) {
        guard let textView = codeTextView, textView.isEditable, let storage = textView.textStorage else { return }
        let change = Self.change(from: textView.string, to: text)
        guard textView.shouldChangeText(in: change.range, replacementString: change.text) else { return }
        storage.replaceCharacters(in: change.range, with: change.text)
        textView.didChangeText()
        editor.onAction?(.save(editor.text))
        sync()
    }

    /// The smallest replacement that makes `old` into `new`: what lies between their common start and their common
    /// end, in UTF-16 units, never between the two halves of a character.
    static func change(from old: String, to new: String) -> (range: NSRange, text: String) {
        let a = Array(old.utf16)
        let b = Array(new.utf16)
        var start = 0
        while start < a.count, start < b.count, a[start] == b[start] { start += 1 }
        while start > 0, start < b.count, UTF16.isTrailSurrogate(b[start]) { start -= 1 }
        var end = 0
        while end < a.count - start, end < b.count - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
        while end > 0, b.count - end > start, UTF16.isTrailSurrogate(b[b.count - end]) { end -= 1 }
        let text = String(decoding: b[start..<(b.count - end)], as: UTF16.self)
        return (NSRange(location: start, length: a.count - start - end), text)
    }

    // MARK: - The template

    /// The template's text: from the sample at once, else read from the host.
    private func readTemplate() {
        guard let review else { return }
        if review.sample != nil {
            template = review.sampleEnvTemplate(of: path)
            return
        }
        let path = self.path
        Task { [weak self] in
            guard self.map({ review.showingEnv($0) }) == true else { return }
            let found = await review.envTemplate(of: path)
            guard let self, review.showingEnv(self) else { return }
            self.template = found
            self.sync()
        }
    }

    // MARK: - The theme

    @objc private func styleChanged(_ note: Notification) {
        // The dock window puts the new theme in `Theme.style` when it hears the same news: drawn after it.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.page.applyColors()
                self.modeSwitch.applyColors()
            }
        }
    }
}

extension ReviewController {
    /// Card A1301. The template of the env file at `path` in the sample (`EnvFile.templateOf`), with its text.
    func sampleEnvTemplate(of path: String) -> (path: String, text: String)? {
        guard let sample else { return nil }
        let paths = sample.listing.items.map(\.path)
        guard let found = EnvFile.templateOf(path, paths: paths), let text = sample.files[found] else { return nil }
        return (found, text)
    }

    /// Card A1301. The template of the env file at `path` on the host, with its text: the first of
    /// `EnvFile.templateCandidates` that `read_file` finds, as `templateOf` picks it. Each is read in turn: the
    /// list of the files may be old, cut, or not read at all. A failure other than "not found" is logged with its
    /// cause, never with a text of a file.
    func envTemplate(of path: String) async -> (path: String, text: String)? {
        guard let key, let connection = connection(key.hostID) else { return nil }
        for candidate in EnvFile.templateCandidates(path) {
            do {
                let file = try await connection.readFile(workspaceID: key.workspaceID, path: candidate)
                guard file.text, !file.binary else { return nil }
                return (candidate, String(decoding: file.data, as: UTF8.self))
            } catch let error as CommandError where error.code == .notFound {
                continue
            } catch {
                NSLog("Bastion: the template %@ of an env file was not read: %@", candidate, "\(error)")
                return nil
            }
        }
        return nil
    }
}
