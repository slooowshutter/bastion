import SwiftUI

struct DataSQLCompletionMenu: View {
    let menu: DataSQLCompletion
    let editor: DataSQLEditor
    var workbench: DataWorkbenchSchema?
    var docked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { box in
                let wide = box.size.width >= DataLook.sidebar + DataLook.inspector(box.size.width)
                let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    choices(size: box.size)
                    if !docked {
                        DataLook.line.frame(width: wide ? 1 : nil, height: wide ? nil : 1)
                        detail.id(menu.index)
                    }
                }
            }
            DataLook.line.frame(height: 1)
            Text("↑ ↓ Move · Return or Tab to insert · Esc to close")
                .foregroundStyle(DataLook.mute).font(DataLook.ui(12)).lineLimit(1)
                .padding(.horizontal, 8).frame(height: DataLook.row)
        }
        .padding(8)
        .background(DataLook.raised)
    }

    private func choices(size: CGSize) -> some View {
        let items = menu.choices.items
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items.indices, id: \.self) { i in
                        let item = items[i]
                        Button { editor.complete(menu, at: i) } label: {
                            HStack {
                                Image(systemName: item.column == nil ? "tablecells" : "rectangle.split.3x1")
                                    .foregroundStyle(DataLook.mute)
                                Text(menu.choices.highlightedName(at: i)).font(DataLook.mono()).lineLimit(1)
                                Spacer(minLength: 0)
                                Text(verbatim: item.column?.type ?? item.scope)
                                    .foregroundStyle(DataLook.soft).lineLimit(1)
                            }
                            .padding(.horizontal, 8).frame(height: DataLook.row)
                            .background(i == menu.index ? DataLook.selected : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Insert \(item.name) from \(item.scope)")
                        .accessibilityValue(Text(verbatim: summary(item)))
                        .accessibilityAddTraits(i == menu.index ? .isSelected : [])
                        .accessibilityIdentifier("data.console.complete.\(i - items.startIndex)")
                        .id(i)
                    }
                }
            }
            .onChange(of: menu.index) { _, i in reader.scrollTo(i) }
            .onChange(of: size) { reader.scrollTo(menu.index) }
        }
    }

    private func summary(_ item: DataSQLCompletion.Item) -> String {
        workbench != nil && item.table != nil ? "Table" : item.summary
    }

    var detail: some View {
        let current = menu.choices.items[menu.index]
        let name = "\(current.scope).\(current.name)"
        return ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: name).font(DataLook.mono())
                Text(verbatim: summary(current)).foregroundStyle(DataLook.soft)
                if workbench == nil, let value = current.reportedDefault {
                    Text(verbatim: "Default \(value)").font(DataLook.mono())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("data.console.complete.default")
                }
                if workbench == nil, !current.comment.isEmpty {
                    Text(verbatim: current.comment).foregroundStyle(DataLook.mute)
                }
                if let table = current.table {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(table.columns.indices, id: \.self) { i in
                            let column = table.columns[i]
                            if workbench?.allows(name, column.name) != false {
                                HStack {
                                    Text(verbatim: column.name).font(DataLook.mono())
                                    Spacer()
                                    Text(verbatim: column.type).foregroundStyle(DataLook.mute)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("data.console.complete.detail")
        }
    }
}
