import AppKit
import BastionKit

@MainActor
final class GetStartedTailnetCard: FlippedView, GSSized {
    private weak var list: GetStartedTailnet?
    private var content = GSGroup([])
    private var radios: [NSButton] = []
    private weak var next: GSButton?

    func show(_ list: GetStartedTailnet?) {
        self.list = list
        radios.removeAll()
        next = nil
        content.removeFromSuperview()
        let heading = gsParagraph("On your tailnet, found by Tailscale", 13.5, color: GS.text, line: 20, weight: .medium)
        let message: String
        var peers: [BNTailnetDevice] = []
        var reading = false
        switch list?.phase {
        case nil:
            message = "Connect to this Mac to list devices, or add a machine manually."
        case .idle:
            message = "List other Macs visible to this Mac."
        case .reading:
            reading = true
            message = "Looking for Macs…"
        case .unavailable(let reason):
            message = "\(reason) You can add a machine manually."
        case .ready(let devices, _):
            peers = devices
            message = peers.isEmpty ? "No other Macs found." : "Choose a Mac to review its address before connecting."
        }
        let status = gsParagraph(message, 12.5, color: GS.mute, line: 18)
        status.identifier = NSUserInterfaceItemIdentifier("getStarted.tailnet.status")
        let find = GSButton(peers.isEmpty ? "Find Macs" : "Refresh", kind: .secondary, size: .small, id: "getStarted.tailnet.read")
        find.isOff = reading || list == nil
        find.isEnabled = !find.isOff
        find.onPress = { [weak self, weak find] in
            guard let self, let window, find?.window === window else { return }
            self.list?.read()
        }
        var rows: [NSView] = [GSRow(lead: nil, words: [heading, status], trail: find)]
        for (index, peer) in peers.enumerated() {
            let radio = NSButton(radioButtonWithTitle: "", target: self, action: #selector(pick(_:)))
            radio.setAccessibilityRole(.radioButton)
            radio.identifier = NSUserInterfaceItemIdentifier("getStarted.tailnet.peer.\(index)")
            let problem = peer.setupProblem
            radio.isEnabled = problem == nil
            let detail = problem.map { "\(peer.address) · \($0)" } ?? peer.address
            radio.setAccessibilityLabel("\(peer.name), \(detail)")
            radios.append(radio)
            let row = GSRow(lead: radio, leadSize: radio.fittingSize.height, words: [
                gsParagraph(peer.name, 13.5, color: GS.text, line: 20, weight: .medium),
                gsParagraph(detail, 12.5, color: GS.soft, line: 18),
            ], trail: nil)
            if radio.isEnabled {
                row.words.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(pickWords(_:))))
            }
            rows.append(row)
        }
        if !peers.isEmpty {
            let button = GSButton("Continue to Add a machine", kind: .secondary, size: .small, id: "getStarted.tailnet.continue")
            button.onPress = { [weak self, weak button] in
                guard let self, let window, button?.window === window else { return }
                self.list?.continueToAdd()
            }
            next = button
            rows.append(GSRow(lead: nil, words: [button], trail: nil))
            updateSelection()
        }
        content = GSGroup(rows)
        addSubview(content)
        needsLayout = true
        superview?.needsLayout = true
    }

    @objc private func pickWords(_ sender: NSClickGestureRecognizer) {
        guard let row = sender.view?.superview as? GSRow, let radio = row.lead as? NSButton else { return }
        pick(radio)
    }

    @objc private func pick(_ sender: NSButton) {
        guard let window, sender.window === window, sender.isEnabled, let index = radios.firstIndex(of: sender) else { return }
        list?.select(index)
        updateSelection()
    }

    private func updateSelection() {
        for (index, radio) in radios.enumerated() {
            radio.state = index == list?.selected ? .on : .off
        }
        next?.isOff = list?.selected == nil
        next?.isEnabled = list?.selected != nil
    }

    func height(forWidth width: CGFloat) -> CGFloat { content.height(forWidth: width) }

    override func layout() {
        super.layout()
        content.frame = bounds
    }
}
