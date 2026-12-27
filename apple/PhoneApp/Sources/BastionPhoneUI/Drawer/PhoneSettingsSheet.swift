import BastionKit
import SwiftUI

// Settings, from the account at the foot of the drawer (d1-claude.tsx `SettingsSheet`): the account, then the
// settings the app had in other places (Voice from Ideas, Machines and Network from the workspaces' pill) and the
// iPhone's notifications. Each opens its own sheet over this one.

private typealias C = PhoneTheme.Color

struct PhoneSettingsSheet<Voice: View>: View {
    var machines: [PhoneMachineRow]
    var actions: WorkspacesActions
    var usageSource: @MainActor (String) -> PhoneUsageSource?
    var limitsSource: @MainActor (String) -> PhoneUsageSource?
    var tools: (@MainActor (String) -> PhoneToolsSnapshot?)?
    var hubRetry: PhoneHubRetry?
    var toolsModel: PhoneModel?
    var voiceSettings: VoiceSettingsStore?
    var alerts: PhoneAlertPreferences?
    var morning: PhoneMorningReminder?
    @State var accountPicker: PhoneAccountPicker? = nil
    var shown = true
    var terminalVisible: @MainActor () -> Bool = { false }
    @State var selectedID: String? = nil
    @ViewBuilder var voice: () -> Voice

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(PhoneOpening.homeKey) private var opensOnHome: Bool?
    @AppStorage(PhoneStepGroup.thoughtsKey, store: PhoneStepGroup.openStore) private var showsThoughts: Bool?
    @AppStorage(PhoneStepGroup.openKey, store: PhoneStepGroup.openStore) private var opensTools: Bool?
    @AppStorage(PhoneChatEntry.timesKey, store: PhoneStepGroup.openStore) private var showsTimes: Bool?
    @State private var showing: Shown?
    @State private var alertTarget: PhoneAlertSettings.Target?
    @State private var priorities: PhoneKeyPrioritiesRead?

    private enum Shown: Hashable, Identifiable {
        case usage, tools, voice, machines(UUID), network
        var id: Self { self }
    }

    private var selected: PhoneMachineRow? {
        if let selectedID { return machines.first { $0.id == selectedID } }
        return machines.first { $0.link == .connected } ?? machines.first
    }

    // Voice follows the Ideas host, even if the drawer selected a different Mac.
    var voiceDetail: String? {
        guard shown, let selected, selected.link == .connected,
              machines.count(where: { $0.id == selected.id }) == 1,
              let voiceSettings, voiceSettings.read, voiceSettings.canEdit,
              let owner = voiceSettings.host.retryMachine?(), owner.source.recordID == selected.id else { return nil }
        let name = voiceSettings.settings.voiceName
        guard name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else { return nil }
        let text = name.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    var priorityTarget: PhoneKeyPrioritiesRead.Target? {
        guard shown, showing == nil, alertTarget == nil, terminalVisible(), let toolsModel, let selected,
              machines.count(where: { $0.id == selected.id }) == 1,
              machines.count(where: { $0.machine.name.lowercased() == selected.machine.name.lowercased() }) == 1
        else { return nil }
        return PhoneKeyPrioritiesRead.Target(selected, on: toolsModel)
    }

    private var machineCount: String { machines.count == 1 ? "1 Mac" : "\(machines.count) Macs" }

    /// Keep all paired Macs and their relative order after the selected one.
    private var preferredMachines: [PhoneMachineRow] {
        guard let selectedID, !selectedID.isEmpty, machines.count(where: { $0.id == selectedID }) == 1,
              let index = machines.firstIndex(where: { $0.id.utf8.elementsEqual(selectedID.utf8) }),
              index != machines.startIndex else { return machines }
        var rows = machines
        let selected = rows.remove(at: index)
        rows.insert(selected, at: 0)
        return rows
    }

    func machinesSheet(visible: @escaping @MainActor () -> Bool) -> MachinesSheet {
        let available = shown && Set(machines.map(\.id)).count == machines.count
        return MachinesSheet(
            machines: preferredMachines, actions: actions,
            terminalModel: available ? toolsModel : nil,
            terminalVisible: { available && terminalVisible() && visible() })
    }

    private var organization: String? {
        guard shown, showing == nil, alertTarget == nil, priorities == nil, let machine = selected, machine.link == .connected,
              machines.count(where: { $0.id == machine.id }) == 1, let host = limitsSource(machine.id),
              host.homeLimits != nil, host.currentLimits(on: machine.id), host.organizations.count == 1,
              let owner = host.organizations.first, !owner.organizationID.isEmpty else { return nil }
        return OrganizationAccounts.display(owner.name)
    }

    private var networkCount: String? {
        guard let machine = selected, machine.link == .connected, let entry = actions.network?.entry(machine.id),
            !entry.reading, entry.error == nil, let count = entry.tailnet?.devices.count else { return nil }
        return count == 1 ? "1 device" : "\(count) devices"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Settings")
                    .phoneFont(20, .semibold)
                    .foregroundStyle(C.text)
                Spacer()
                Button("Done") { dismiss() }
                    .phoneFont(16, .semibold)
                    .foregroundStyle(C.accent)
                    .accessibilityIdentifier("settings.done")
            }
            .padding(.top, 24)
            .padding(.bottom, 20)
            ScrollView {
                VStack(alignment: .leading, spacing: PhoneTheme.Home.sectionTop) {
                    profile
                    PhoneHomeUsage(machines: machines, shown: shown && showing == nil && alertTarget == nil && priorities == nil,
                                   source: limitsSource,
                                   settings: nil, accountPicker: accountPicker, accountVisible: {
                                       terminalVisible() && showing == nil && alertTarget == nil && priorities == nil
                                   })
                        .environment(\.phoneUsageMachine, $selectedID)
                    VStack(spacing: 0) {
                        row("Usage", symbol: "chart.bar", id: "usage") { showing = .usage }
                        if tools != nil {
                            row("Tools", symbol: "wrench.and.screwdriver", id: "tools") { showing = .tools }
                        }
                        row("Voice", symbol: "waveform", id: "voice", detail: voiceDetail) { showing = .voice }
                        row("Machines", symbol: "desktopcomputer", id: "machines", detail: machineCount) { showing = .machines(UUID()) }
                        if actions.network != nil {
                            row("Network", symbol: "wifi", id: "network", detail: networkCount) { showing = .network }
                        }
                        opening
                        appearance
                        if let alerts {
                            let target = PhoneAlertSettings.Target(selected, preferences: alerts)
                            row("Agent alerts", symbol: "bell.badge", id: "alerts", detail: target.machine?.machine.name) {
                                alertTarget = target
                            }
                        }
                        row("Notifications", symbol: "bell", id: "notifications", outside: true) {
                            PhoneRoot.openSettings()
                        }
                        if let morning { morningBrief(morning) }
                        if toolsModel != nil {
                            let target = priorityTarget
                            row("API key priorities", symbol: "key", id: "keyPriorities") {
                                guard let target, target == priorityTarget, priorities == nil else { return }
                                priorities = PhoneKeyPrioritiesRead(target)
                            }
                            .disabled(target == nil)
                        }
                        thoughts
                        toolGroups
                        times
                    }
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(C.surface))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(C.line))
                }
                .padding(.bottom, PhoneTheme.Home.sectionTop)
            }
        }
        .padding(.horizontal, PhoneTheme.Metric.side + 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.bg.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationCornerRadius(24)
        .presentationBackground(C.bg)
        .sheet(item: $showing) { shown in
            switch shown {
            case .usage:
                PhoneUsageSheet(machines: machines, source: usageSource, selectedID: selectedID, accountPicker: accountPicker,
                    changes: toolsModel.map { model in
                        let visible: @MainActor () -> Bool = { [route = $showing, active = self.shown, terminalVisible] in
                            active && terminalVisible() && route.wrappedValue == .usage
                        }
                        return (model, visible)
                    })
            case .tools:
                if let tools {
                    PhoneToolsSheet(machines: machines, source: tools, retry: self.shown ? hubRetry : nil,
                                    model: self.shown ? toolsModel : nil, selectedID: selected?.id)
                }
            case .voice: voice()
            case .machines:
                machinesSheet { [route = $showing] in route.wrappedValue == shown }
            case .network:
                if let network = actions.network { NetworkSheet(machines: preferredMachines, network: network) }
            }
        }
        .sheet(item: $alertTarget) { target in
            if let alerts {
                PhoneAlertSettings(target: target, preferences: alerts) { [route = $alertTarget, mac = $selectedID] in
                    shown && route.wrappedValue?.id == target.id &&
                        (mac.wrappedValue == nil || mac.wrappedValue == target.machine?.id)
                }
            }
        }
        .sheet(item: $priorities) { reader in
            if let toolsModel {
                PhoneKeyPrioritiesSheet(reader: reader, model: toolsModel) { [route = $priorities, mac = $selectedID] in
                    route.wrappedValue === reader && priorityTarget == reader.target &&
                        (mac.wrappedValue == nil || mac.wrappedValue == reader.target.link.source.recordID)
                }
            }
        }
        .onChange(of: priorityTarget) { _, target in
            guard let priorities, priorities.target != target else { return }
            priorities.close()
            self.priorities = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.settings")
    }

    private var profile: some View {
        let name = selected?.machine.name ?? "Bastion"
        let detail = [organization, machineCount, "this iPhone"].compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 12) {
            if selected == nil, let mark = bastionMark {
                mark.resizable()
                    .frame(width: 48, height: 48)
                    .accessibilityHidden(true)
            } else {
                Text(verbatim: String(name.prefix(1)).uppercased())
                    .phoneFont(20, .semibold)
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(C.accent))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).phoneFont(17, .semibold).foregroundStyle(C.text)
                Text(verbatim: detail).phoneFont(13.5).foregroundStyle(C.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(name), \(detail)"))
        .accessibilityIdentifier("settings.profile")
    }

    private var opening: some View {
        let home = opensOnHome == true
        return Menu {
            Picker("Open on", selection: Binding(get: { home }, set: { opensOnHome = $0 ? true : nil })) {
                Text("Home").tag(true)
                Text("Last chat").tag(false)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "house").phoneFont(16).foregroundStyle(C.soft)
                    .frame(width: 24).accessibilityHidden(true)
                ViewThatFits(in: .horizontal) {
                    HStack { openingText(home).fixedSize() }
                    VStack(alignment: .leading) { openingText(home) }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").phoneFont(12.5, .semibold).foregroundStyle(C.faint)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .overlay(alignment: .bottom) { Rectangle().fill(C.line).frame(height: 1).padding(.leading, 50) }
        .accessibilityLabel("Open on")
        .accessibilityValue(home ? "Home" : "Last chat")
        .accessibilityIdentifier("settings.opening")
    }

    @ViewBuilder private func openingText(_ home: Bool) -> some View {
        Text("Open on").phoneFont(16).foregroundStyle(C.text)
        Text(home ? "Home" : "Last chat").phoneFont(14.5).foregroundStyle(C.soft)
    }

    private func morningBrief(_ reminder: PhoneMorningReminder) -> some View {
        let visible = shown && showing == nil && alertTarget == nil && priorities == nil
        return VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
            Toggle(isOn: Binding(get: { reminder.enabled }, set: { on in
                guard visible, terminalVisible(), reminder.canChange else { return }
                reminder.set(on)
            })) {
                HStack(spacing: 12) {
                    Image(systemName: "sunrise").phoneFont(16).foregroundStyle(C.soft)
                        .frame(width: 24).accessibilityHidden(true)
                    Text("Morning brief at \(Limits.morningBriefHour)").phoneFont(16).foregroundStyle(C.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch).tint(C.accent)
            .disabled(!visible || !reminder.canChange)
            .accessibilityIdentifier("settings.morning")
            Text("This iPhone reminds you to check Home daily at \(Limits.morningBriefHour):00 AM local time. No overnight summary is generated.")
                .accessibilityIdentifier("settings.morning.description")
            if let explanation = reminder.explanation {
                Text(verbatim: explanation).accessibilityIdentifier("settings.morning.status")
            }
        }
        .phoneFont(PhoneTheme.Home.detailSize).foregroundStyle(C.soft)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14).padding(.vertical, PhoneTheme.Home.gap)
        .overlay(alignment: .bottom) { Rectangle().fill(C.line).frame(height: 1).padding(.leading, 50) }
    }

    private var thoughts: some View {
        Toggle(isOn: Binding(get: { showsThoughts != false }, set: { showsThoughts = $0 ? nil : false })) {
            HStack(spacing: 12) {
                Image(systemName: "brain").phoneFont(16).foregroundStyle(C.soft)
                    .frame(width: 24).accessibilityHidden(true)
                Text("What the agent thought").phoneFont(16).foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch).tint(C.accent)
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .accessibilityLabel("What the agent thought")
        .accessibilityHint("Show the thought lines the agent shared in chat.")
        .accessibilityIdentifier("settings.thinking")
    }

    private var toolGroups: some View {
        Toggle(isOn: Binding(get: { opensTools == true }, set: { opensTools = $0 ? true : nil })) {
            HStack(spacing: 12) {
                Image(systemName: "list.bullet").phoneFont(16).foregroundStyle(C.soft)
                    .frame(width: 24).accessibilityHidden(true)
                Text("Open tool groups").phoneFont(16).foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch).tint(C.accent)
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .accessibilityLabel("Open tool groups")
        .accessibilityHint("Show tool rows by default in new groups without thoughts.")
        .accessibilityIdentifier("settings.toolsOpen")
    }

    private var times: some View {
        Toggle(isOn: Binding(get: { showsTimes != false }, set: { showsTimes = $0 ? nil : false })) {
            HStack(spacing: 12) {
                Image(systemName: "clock").phoneFont(16).foregroundStyle(C.soft)
                    .frame(width: 24).accessibilityHidden(true)
                Text("Times and durations").phoneFont(16).foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch).tint(C.accent)
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .accessibilityLabel("Times and durations")
        .accessibilityHint("Show message times and how long each reply took when reported.")
        .accessibilityIdentifier("settings.times")
    }

    private var appearance: some View {
        let dark = colorScheme == .dark
        return HStack(spacing: 12) {
            Image(systemName: dark ? "moon" : "sun.max").phoneFont(16).foregroundStyle(C.soft)
                .frame(width: 24).accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack { appearanceText(dark: dark) }
                VStack(alignment: .leading) { appearanceText(dark: dark) }
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(C.line).frame(height: 1).padding(.leading, 50) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.appearance")
    }

    @ViewBuilder private func appearanceText(dark: Bool) -> some View {
        Text("Appearance").phoneFont(16).foregroundStyle(C.text)
        Text(dark ? "Dark · follows iPhone" : "Light · follows iPhone").phoneFont(14.5).foregroundStyle(C.soft)
    }

    private func row(
        _ title: String, symbol: String, id: String, detail: String? = nil, outside: Bool = false,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).phoneFont(16).foregroundStyle(C.soft).frame(width: 24)
                Text(title).phoneFont(16).foregroundStyle(C.text)
                Spacer(minLength: 0)
                if let detail { Text(verbatim: detail).phoneFont(14.5).foregroundStyle(C.soft) }
                Image(systemName: outside ? "arrow.up.right" : "chevron.right").phoneFont(12.5, .semibold).foregroundStyle(C.faint)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .overlay(alignment: .bottom) { Rectangle().fill(C.line).frame(height: 1).padding(.leading, 50) }
        .accessibilityIdentifier("settings.\(id)")
    }
}
