import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class Selection4250 {
    var generation = 1
    var voice = "  Claire  "
    var reads = 0

    var host: IdeasHost {
        IdeasHost(run: { _ in throw IdeasError.unexpected }, isReady: { true }, name: { "Office" }, wake: {},
                  retryMachine: {
                      .init(source: .init(recordID: "work", hostID: "office", connection: ObjectIdentifier(self),
                                          generation: self.generation),
                            commandGeneration: self.generation, device: "phone", epoch: 1)
                  },
                  runVoiceSettings: { _, command in
                      guard case .readVoiceSettings = command else { throw IdeasError.unexpected }
                      self.reads += 1
                      return .with {
                          $0.voiceSettings.voiceID = "fixture"
                          $0.voiceSettings.voiceName = self.voice
                          $0.voiceSettings.stored = true
                      }
                  })
    }
}

@MainActor @Test func a4250_settingsOnlyNamesTheCurrentIdeasVoiceForItsOwnMac() async {
    let source = Selection4250()
    let store = VoiceSettingsStore(host: source.host)
    let work = PhoneMachineRow(recordID: "work", machine: .work, address: "office", link: .connected)
    let home = PhoneMachineRow(recordID: "home", machine: .home, address: "home", link: .connected)
    func detail(_ choices: [PhoneMachineRow], _ id: String = "work") -> String? {
        let view = PhoneSettingsSheet(machines: choices, actions: .none, usageSource: { _ in nil },
                                      limitsSource: { _ in nil }, voiceSettings: store, selectedID: id) { EmptyView() }
        return view.voiceDetail
    }
    #expect(detail([work]) == nil)
    await store.connected()
    #expect(detail([work, home]) == "Claire")
    #expect(detail([work, home], "home") == nil)
    #expect(detail([work, work]) == nil)
    var offline = work
    offline.link = .connecting
    #expect(detail([offline]) == nil)
    #expect(source.reads == 1)
    source.generation += 1
    #expect(detail([work]) == nil)
    for name in [" ", "A\nB", "A\u{202e}B"] {
        source.voice = name
        await store.connected()
        #expect(detail([work]) == nil)
    }
}
