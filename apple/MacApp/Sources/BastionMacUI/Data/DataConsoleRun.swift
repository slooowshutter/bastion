import AppKit
import BastionKit
import SwiftUI

extension BNDataResult {
    var consoleFacts: [String] {
        // Zero cannot distinguish an omitted duration from a sub-millisecond run.
        let time = elapsedMs > 0 ? "\(elapsedMs) ms" : ""
        var facts: [String] = []
        if !hasError, !columns.isEmpty {
            let count = self.rows.count
            let format = IntegerFormatStyle<Int>(locale: Locale(identifier: "en_US"))
            let rows = count == 1 ? "1 row" : "\(count.formatted(format)) rows"
            let duration = time.isEmpty ? "" : " in \(time)"
            if !more {
                facts.append(rows + duration)
            } else if count == Limits.dataQueryRowsMax {
                facts.append("First \(rows)" + duration)
            } else {
                facts.append("\(count.formatted(format)) shown" + duration)
                facts.append(count < Limits.dataQueryRowsMax
                    ? "First \(Limits.dataQueryRowsMax.formatted(format)) rows at most"
                    : "More rows excluded")
            }
        } else if !time.isEmpty {
            facts.append(time)
        }
        return facts
    }
}

struct DataConsoleRun {
    let history: DataHistory.Run
    var id: String { history.id }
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
