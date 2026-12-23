import SwiftUI

struct DataTableTabs: View {
    @ObservedObject var model: DataModel
    let source: DataRowFilterSource
    let add: () -> Void
    @State private var presentation: UUID?

    var body: some View {
        let current = model.tableTabs.first { $0.matches(model.namespace, model.object?.name ?? "") }?.id
        HStack(spacing: 4) {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 4) {
                        ForEach(model.tableTabs) { item in
                            chip(item, selected: item.id == current)
                        }
                    }
                }
                .onChange(of: current, initial: true) {
                    if let current { reader.scrollTo(current) }
                }
            }
            Button { [presentation] in
                guard presentation != nil, presentation == self.presentation,
                      !model.busy, source == model.tableTabSource else { return }
                add()
            } label: {
                Image(systemName: "plus").frame(width: DataLook.row, height: DataLook.row)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Open a table").accessibilityIdentifier("data.table.tab.add")
            .help("Open a table")
        }
        .frame(height: DataLook.row)
        .padding(.horizontal, 12).padding(.bottom, 4)
        .disabled(model.busy || presentation == nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Open tables")
        .onAppear { presentation = UUID() }
        .onDisappear { presentation = nil }
    }

    private func chip(_ item: DataModel.PreviousTable, selected: Bool) -> some View {
        let label = "\(item.namespace).\(item.name)"
        return HStack(spacing: 0) {
            Button { [presentation] in
                guard presentation != nil, presentation == self.presentation else { return }
                model.selectTableTab(item.id, from: source)
            } label: {
                Text(verbatim: label).lineLimit(1).font(DataLook.ui(13, selected ? .medium : .regular))
                    .foregroundStyle(selected ? DataLook.text : DataLook.soft)
                    .padding(.leading, 10).padding(.trailing, selected ? 10 : 0)
                    .frame(height: DataLook.row).contentShape(Rectangle())
            }
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("data.table.tab")
            if !selected {
                Button { [presentation] in
                    guard presentation != nil, presentation == self.presentation else { return }
                    model.closeTableTab(item.id, from: source)
                } label: {
                    Image(systemName: "xmark").font(DataLook.ui(11)).foregroundStyle(DataLook.mute)
                        .frame(width: DataLook.row, height: DataLook.row).contentShape(Rectangle())
                }
                .accessibilityLabel(Text(verbatim: "Close \(label)"))
                .accessibilityIdentifier("data.table.tab.close")
                .help("Close \(label)")
            }
        }
        .background(selected ? DataLook.selected : DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
    }
}
