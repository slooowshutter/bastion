import SwiftUI

@MainActor
final class SpendComparisonReader: ObservableObject {
    enum Phase {
        case idle
        case reading
        case ready(ModelSpendChange)
        case unavailable
    }

    private var request: ModelSpendChange.Request?
    private(set) var task: Task<Void, Never>?
    @Published private var state = Phase.idle

    func phase(_ item: ModelSpendChange.Request) -> Phase {
        item == request ? state : .idle
    }

    func close() {
        task?.cancel()
        task = nil
        request = nil
        state = .idle
    }

    func start(_ item: ModelSpendChange.Request, read: @escaping @MainActor (ModelSpendChange.Request) async throws -> ModelSpendChange) {
        guard task == nil else { return }
        request = item
        state = .reading
        task = Task { [weak self] in
            guard !Task.isCancelled, self?.request == item else { return }
            let result: Phase
            do {
                let value = try await read(item)
                result = value.request == item ? .ready(value) : .unavailable
            } catch {
                result = .unavailable
            }
            guard !Task.isCancelled, let self, self.request == item else { return }
            self.task = nil
            self.state = result
        }
    }

    static func period(_ comparison: WorkspaceSpend.Comparison) -> String {
        switch comparison {
        case .previousDay: "yesterday at this time"
        case .previousWeek: "last week at this time"
        case .rolling: "the previous 7 days"
        }
    }

    static func label(_ value: Double, locale: Locale) -> String {
        if value == 0 { return "No change" }
        let style = FloatingPointFormatStyle<Double>.Percent(locale: locale)
            .precision(.fractionLength(1)).sign(strategy: .always())
        let result = value.formatted(style)
        if result == (value.sign == .minus ? -0.0 : 0.0).formatted(style) {
            return value > 0 ? "Slight increase" : "Slight decrease"
        }
        return result
    }
}

public struct ModelSpendComparison: View {
    private let request: ModelSpendChange.Request
    private let increase: Color
    private let decrease: Color
    private let read: @MainActor (ModelSpendChange.Request) async throws -> ModelSpendChange
    @StateObject private var reader = SpendComparisonReader()
    @Environment(\.locale) private var locale

    public init(
        _ request: ModelSpendChange.Request, increase: Color, decrease: Color,
        read: @escaping @MainActor (ModelSpendChange.Request) async throws -> ModelSpendChange
    ) {
        self.request = request
        self.increase = increase
        self.decrease = decrease
        self.read = read
    }

    public var body: some View {
        let period = SpendComparisonReader.period(request.period)
        VStack(alignment: .leading, spacing: 5) {
            switch reader.phase(request) {
            case .idle:
                Button("Compare with \(period)") { reader.start(request, read: read) }
                    .accessibilityIdentifier("usage.models.compare")
            case .reading:
                Text("Comparing reported prices…")
                Button("Cancel") { reader.close() }
            case .unavailable:
                Text("A comparison needs complete reported prices for both periods.")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("usage.models.unavailable")
                Button("Try again") { reader.start(request, read: read) }
            case .ready(let change):
                changeLabel(change, period: period)
                Button("Hide comparison") { reader.close() }
            }
        }
        .onChange(of: request) { reader.close() }
        .onDisappear { reader.close() }
    }

    private func changeLabel(_ change: ModelSpendChange, period: String) -> some View {
        let fraction = change.fraction
        let color = fraction > 0 ? increase : fraction < 0 ? decrease : Color.secondary
        let changeText = SpendComparisonReader.label(fraction, locale: locale)
        let before = WorkspaceSpend.dollars(change.priorTotal)
        let baseline = "vs. \(before) reported for \(period)"
        return ViewThatFits(in: .horizontal) {
            HStack { pill(changeText, color); Text(verbatim: baseline).fixedSize() }
            VStack(alignment: .leading) { pill(changeText, color); Text(verbatim: baseline) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Reported model spending, \(changeText) \(baseline)"))
        .accessibilityIdentifier("usage.models.change")
    }

    private func pill(_ text: String, _ color: Color) -> some View {
        Text(verbatim: text)
            .monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }
}
