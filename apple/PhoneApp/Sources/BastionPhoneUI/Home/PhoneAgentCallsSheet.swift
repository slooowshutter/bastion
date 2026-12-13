import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneAgentCallsSheet: View {
    let calls: [PhoneAgentCalls.Call]
    @Environment(\.dismiss) private var dismiss
    @State private var category: String?
    @State private var expanded: String?

    var body: some View {
        let groups = Dictionary(grouping: calls, by: \.category)
        let shown = category.flatMap { groups[$0] } ?? calls
        VStack(alignment: .leading, spacing: H.gap) {
            HStack {
                Text("Tool calls").phoneFont(H.sectionSize, .semibold).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("Done") { dismiss() }
                    .frame(minHeight: M.tap)
                    .foregroundStyle(C.accent)
                    .accessibilityIdentifier("calls.done")
            }
            Text("Loaded history only, newest first")
                .phoneFont(H.detailSize).foregroundStyle(C.soft)
            ScrollView(.horizontal) {
                HStack(spacing: H.gap) {
                    filter(nil, count: calls.count)
                    ForEach(groups.keys.sorted(), id: \.self) { key in
                        filter(key, count: groups[key]?.count ?? 0)
                    }
                }
            }
            .scrollIndicators(.hidden)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: H.gap) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, call in
                        row(call, index: index)
                    }
                }
            }
            .id(category)
        }
        .buttonStyle(PhonePlainStyle())
        .padding(M.cardInside)
        .foregroundStyle(C.text)
        .background(C.bg.ignoresSafeArea())
        .textSelection(.disabled)
        .presentationDragIndicator(.visible)
    }

    private func filter(_ key: String?, count: Int) -> some View {
        let title = key ?? "All"
        let selected = key == category
        return Button {
            expanded = nil
            category = key
        } label: {
            Text(verbatim: "\(title) · \(PhoneFormat.count(count))")
                .phoneFont(H.rowSize, .medium)
                .foregroundStyle(selected ? C.accent : C.soft)
                .padding(.horizontal, M.cardInside)
                .frame(minHeight: M.tap)
                .background(C.surface, in: Capsule())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("calls.filter.\(title)")
    }

    private func row(_ call: PhoneAgentCalls.Call, index: Int) -> some View {
        let open = call.id == expanded
        let title = call.title
        let when = call.when == 0 ? "" : Date(timeIntervalSince1970: Double(call.when) / 1000)
            .formatted(date: .abbreviated, time: .standard)
        let detail = [title == call.category ? "" : call.category, call.status, when]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: H.gap) {
            Button {
                expanded = open ? nil : call.id
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: H.gap) {
                        Text(verbatim: title).phoneFont(H.rowSize, .medium)
                        Text(verbatim: detail).phoneFont(H.detailSize).foregroundStyle(call.failed ? C.del : C.soft)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: open ? "chevron.up" : "chevron.down").foregroundStyle(C.soft).accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading)
                .frame(minHeight: M.tap)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(verbatim: "\(title), \(detail)"))
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("calls.row.\(index)")
            if open {
                field("Input", text: call.input, id: "calls.input")
                field(call.failed ? "Error" : "Output", text: call.output, id: "calls.output")
            }
        }
        .padding(M.cardInside)
        .background(C.surface, in: RoundedRectangle(cornerRadius: M.cardRadius))
    }

    private func field(_ heading: String, text: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: H.gap) {
            Text(verbatim: heading).phoneFont(H.detailSize, .semibold).foregroundStyle(C.soft).accessibilityAddTraits(.isHeader)
            Text(verbatim: text).phoneFont(H.detailSize, mono: true)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(id)
        }
    }
}
