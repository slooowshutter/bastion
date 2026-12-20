import AppKit
import Combine
import SwiftUI

@MainActor
final class GetStartedHome: FlippedView, GSSized {
    private let host: NSHostingController<HomeConnections>
    private var changes: AnyCancellable?

    init(setup: GetStartedView) {
        let access = HomeAccess.shared
        host = NSHostingController(rootView: HomeConnections(tokens: GS.tokens, onboarding: true, access: access))
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("getStarted.home")
        addSubview(host.view)
        changes = access.objectWillChange.sink { [weak setup] _ in
            setup?.needsLayout = true
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func height(forWidth width: CGFloat) -> CGFloat {
        ceil(host.sizeThatFits(in: NSSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    override func layout() {
        super.layout()
        host.view.frame = bounds
    }
}
