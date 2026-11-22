import PitwallKit
import SwiftUI

/// Device preferences for future conversations; saving never changes an open chat.
struct PhoneChatSettings: View {
    var choices: [NewChatModel]
    @Binding var selected: NewChatModel?
    var save: (NewChatModel) -> Void
    var done: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Default model for new chats") {
                    ForEach(choices) { choice in
                        Button {
                            save(choice)
                            selected = choice
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(choice.name)
                                    Text(choice.agentName).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if selected?.id == choice.id { Image(systemName: "checkmark") }
                            }
                        }
                        .accessibilityIdentifier("settings.defaultModel.\(choice.id)")
                    }
                }
                Section {
                    Text("The + button starts an empty conversation with this model. Existing conversations keep their agent.")
                }
            }
            .navigationTitle("Chat settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) } }
        }
    }
}
