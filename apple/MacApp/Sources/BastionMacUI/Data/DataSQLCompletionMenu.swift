import SwiftUI

struct DataSQLCompletionMenu: View {
    let menu: DataSQLCompletion
    let editor: DataSQLEditor

    var body: some View {
        let items = menu.choices.items
        let current = items[menu.index]
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(items.indices, id: \.self) { i in
                                let item = items[i]
                                Button { editor.complete(menu, at: i) } label: {
                                    HStack {
                                        Image(systemName: item.column == nil ? "tablecells" : "rectangle.split.3x1")
                                            .foregroundStyle(DataLook.mute)
                                        Text(verbatim: item.name).font(DataLook.mono()).lineLimit(1)
                                        Spacer(minLength: 0)
                                        Text(verbatim: item.column?.type ?? item.scope)
                                            .foregroundStyle(DataLook.soft).lineLimit(1)
                                    }
                                    .padding(.horizontal, 8).frame(height: DataLook.row)
                                    .background(i == menu.index ? DataLook.selected : .clear, in: RoundedRectangle(cornerRadius: 6))
                                    .contentShape(Rectangle())
                                }
                                .accessibilityLabel("Insert \(item.name) from \(item.scope)")
                                .accessibilityValue(Text(verbatim: item.summary))
                                .accessibilityAddTraits(i == menu.index ? .isSelected : [])
                                .accessibilityIdentifier("data.console.complete.\(i - items.startIndex)")
                                .id(i)
                            }
                        }
                    }
                    .onChange(of: menu.index) { _, i in reader.scrollTo(i) }
                }
                DataLook.line.frame(width: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: "\(current.scope).\(current.name)").font(DataLook.mono())
                        Text(verbatim: current.summary).foregroundStyle(DataLook.soft)
                        if !current.comment.isEmpty {
                            Text(verbatim: current.comment).foregroundStyle(DataLook.mute)
                        }
                        if let table = current.table {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(table.columns.indices, id: \.self) { i in
                                    let column = table.columns[i]
                                    HStack {
                                        Text(verbatim: column.name).font(DataLook.mono())
                                        Spacer()
                                        Text(verbatim: column.type).foregroundStyle(DataLook.mute)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .accessibilityIdentifier("data.console.complete.detail")
                }
                .id(menu.index)
            }
            DataLook.line.frame(height: 1)
            Text("↑ ↓ Move · Return or Tab to insert · Esc to close")
                .foregroundStyle(DataLook.mute).font(DataLook.ui(12)).lineLimit(1)
                .padding(.horizontal, 8).frame(height: DataLook.row)
        }
        .padding(8)
        .background(DataLook.raised)
    }
}
