#if os(iOS)
import PitwallKit
import SwiftUI
import UIKit

// Card A1502 (CONTRACTS-15.md 5.1). The one door of the share extension: its
// principal class (`apple/PhoneApp/ShareExtension/`) hosts what this gives.
// Nothing on this path touches `UIApplication.shared`: an extension has none.

public enum ShareExtensionEntry {
    /// The card of 5.2 for the items of `context`, in a hosting controller.
    /// Cancel and the end of a save complete or cancel `context`'s request.
    @MainActor public static func controller(for context: NSExtensionContext?) -> UIViewController {
        let items = context?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let folder = SharedFolder.standard()
        var hosts: [HostRecord] = []
        if let folder {
            do {
                hosts = try folder.hosts.read()
            } catch {
                // The card still keeps the idea; the app sends it.
                shareLog.error("the shared host records cannot be read: \(String(describing: error), privacy: .public)")
            }
        }
        let flow = ShareFlow(
            inbox: folder?.inbox, hosts: hosts,
            send: { item, photos, record in await ShareSender.live(for: record).send(item, photos: photos, to: record) },
            pageTitle: { await ShareContent.pageTitle(of: $0) },
            finish: { completed in
                if completed {
                    context?.completeRequest(returningItems: nil)
                } else {
                    context?.cancelRequest(withError: CocoaError(.userCancelled))
                }
            })
        let controller = UIHostingController(rootView: ShareFlowCard(flow: flow).dynamicTypeSize(...PhoneTheme.largestTextSize))
        controller.overrideUserInterfaceStyle = .dark
        controller.view.backgroundColor = UIColor(PhoneTheme.Color.surface)
        Task { await flow.load(items) }
        return controller
    }
}

/// The card on the values of a flow.
private struct ShareFlowCard: View {
    let flow: ShareFlow

    var body: some View {
        ShareCard(
            values: flow.values,
            actions: ShareCardActions(
                cancel: { flow.cancel() }, save: { flow.save(title: $0, note: $1) }, done: { flow.done() }))
    }
}
#endif
