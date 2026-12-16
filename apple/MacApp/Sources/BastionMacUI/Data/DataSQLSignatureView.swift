import SwiftUI

struct DataSQLSignatureView: View {
    let signature: DataSQLSignature
    let insert: (String) -> Void

    private var example: AttributedString {
        var result = AttributedString(signature.name + "(")
        for (index, name) in signature.arguments.enumerated() {
            if index != 0 { result.append(AttributedString(", ")) }
            var argument = AttributedString(name)
            if index == signature.active {
                argument.font = DataLook.mono().bold()
                argument.foregroundColor = DataLook.text
            }
            result.append(argument)
        }
        result.append(AttributedString(") → " + signature.returns))
        return result
    }

    private var spoken: String {
        let arguments = signature.arguments.joined(separator: ", ")
        let current = signature.active.map { " Current parameter, \(signature.arguments[$0])." } ?? ""
        return "\(signature.name)(\(arguments)) returns \(signature.returns).\(current) \(signature.doc)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            descriptionText
            if !signature.examples.isEmpty {
                Menu("Insert example") {
                    ForEach(signature.examples, id: \.self) { value in
                        Button { insert(value) } label: { Text(verbatim: value) }
                    }
                }
                .fixedSize()
                .controlSize(.small)
                .accessibilityIdentifier("data.console.argument")
            }
        }
    }

    private var descriptionText: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(example).font(DataLook.mono()).foregroundStyle(DataLook.soft)
            Text(verbatim: signature.doc).font(DataLook.ui(12)).foregroundStyle(DataLook.mute)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
        .accessibilityIdentifier("data.console.signature")
    }
}
