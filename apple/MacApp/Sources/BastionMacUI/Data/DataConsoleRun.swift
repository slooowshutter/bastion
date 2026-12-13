import AppKit
import BastionKit
import SwiftUI

struct DataConsoleRun {
    let id: String
    let statement: DataStatement?
    let started = ContinuousClock.now

    static func elapsed(_ duration: Duration) -> String {
        duration.formatted(.units(allowed: [.seconds], width: .abbreviated, fractionalPart: .show(length: 1)))
    }

    var runningLabel: String {
        "Running, \(Self.elapsed(started.duration(to: .now)))  ·  Statement timeout \(Limits.dataQueryTimeout.formatted()) s"
    }

    struct Stop {
        enum Status: Equatable {
            case sending
            case requested
            case failed(String)
        }

        let run: DataConsoleRun
        let elapsed: Duration
        var status = Status.sending

        // The host acknowledges stop_data_run even for an unknown or ended run.
        var message: String {
            let prefix = "Stopped waiting after \(DataConsoleRun.elapsed(elapsed)). "
            switch status {
            case .sending: return prefix + "Sending the stop request…"
            case .requested: return prefix + "The host received the request. Database cancellation is unconfirmed."
            case .failed(let reason): return prefix + "The query may still be running. Stop failed. \(reason)"
            }
        }
    }
}

struct DataConsoleStopped: View {
    let stopped: DataConsoleRun.Stop
    let editor: DataSQLEditor
    let sql: String
    let hasPrevious: Bool
    @State private var selection: NSRange?

    var body: some View {
        HStack {
            Text(verbatim: stopped.message + (hasPrevious ? " Showing the previous result." : ""))
                .foregroundStyle(DataLook.soft)
                .accessibilityIdentifier("data.console.stopped")
            Spacer(minLength: 0)
            if stopped.status == .requested, let source = stopped.run.statement {
                Button("Run again") { editor.repeatQuery(stopped) }
                    .disabled(selection.map { !source.matches(sql, selection: $0) } ?? true)
                    .buttonStyle(.bordered).fixedSize()
                    .accessibilityIdentifier("data.console.repeat")
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
        .onAppear { selection = editor.textView?.selectedRange() }
        .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification,
                                                       object: editor.textView)) { _ in
            selection = editor.textView?.selectedRange()
        }
    }
}
