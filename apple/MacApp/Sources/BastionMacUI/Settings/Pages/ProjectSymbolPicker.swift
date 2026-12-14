import AppKit
import BastionKit
import SwiftUI

/// A pick can only go to the live project that supplied the controls.
struct ProjectSymbolTarget: Equatable {
    let mac: LiveMachineTarget
    let epoch: UInt32
    let created: UInt64
    let workspace: String?
    let owner: ObjectIdentifier

    @MainActor init?(_ ref: ProjectSettingsRef, in settings: SettingsModel) {
        guard settings.page == .projects, settings.query.isEmpty, !settings.confirmingRestore,
              let app = settings.app, app.work.settingsProject == ref, app.work.isConnected(ref.hostID),
              let mac = LiveMachineTarget.resolve(ref.hostID, in: app),
              let epoch = app.hosts[ref.hostID]?.state.epoch,
              app.work.settingsProjects.count(where: { $0.projectID == ref.projectID }) == 1,
              let project = app.work.settingsHost(of: ref)?.project, !project.chief,
              project.projectID.utf8.elementsEqual(ref.projectID.utf8), project.createdMs > 0 else { return nil }
        self.mac = mac
        self.epoch = epoch
        self.created = project.createdMs
        workspace = app.work.selectedWorkspaceID
        owner = ObjectIdentifier(settings)
    }
}

/// The host keeps only the PNG. Never treat another upload as a symbol selection.
struct ProjectSymbol: Equatable {
    let name: String
    let color: UInt32

    @MainActor func image() -> Data? {
        guard groupSymbols.contains(name), ProjectFace.colors.contains(color),
              NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil,
              let pixels = Limits.projectIconSides.first else { return nil }
        let side = CGFloat(pixels)
        let ink = Color(nsColor: SidebarMetrics.iconColor(color))
        let tile = Image(systemName: name)
            .resizable().scaledToFit()
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(ink)
            .frame(width: side * ProjectFace.letterRatio, height: side * ProjectFace.letterRatio)
            .frame(width: side, height: side)
            .background(RoundedRectangle(cornerRadius: side * ProjectFace.cornerRatio).fill(ink.opacity(ProjectFace.tintAlpha)))
        guard let bitmap = ImageRenderer(content: tile).cgImage,
              let bytes = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:])
        else { return nil }
        return ProjectIconRender.png(from: bytes)
    }

    struct Receipt {
        let target: ProjectSymbolTarget
        let symbol: ProjectSymbol
        let image: Data

        func matches(_ icon: BNProjectIcon) -> Bool {
            icon.pick == "upload" && icon.source == "upload" && icon.image == image
        }
    }
}

struct ProjectSymbolPicker: View {
    private typealias M = ProjectIconMetrics
    @ObservedObject var model: ProjectIconBlockModel
    let project: BNProject
    let target: ProjectSymbolTarget?
    let tokens: StyleTokens

    @State private var displayed: (target: ProjectSymbolTarget, generation: Int)?
    @State private var tint: UInt32?

    private var selected: ProjectSymbol? {
        guard let receipt = model.receipt, receipt.target == target,
              receipt.matches(project.icon) else { return nil }
        return receipt.symbol
    }

    private var color: UInt32 {
        if let chosen = selected?.color ?? tint { return chosen }
        if case .letter(_, let initial) = ProjectFace.letter(of: project.name) { return initial }
        return SidebarMetrics.namedColors[0].hex
    }

    var body: some View {
        let chosen = selected
        let color = self.color
        let visit = model.symbolVisit
        let enabled = displayed?.target == target && displayed != nil && model.pickerAvailable
            && (model.receipt == nil || chosen != nil)
        VStack(alignment: .leading, spacing: M.groupRowGap) {
            Text("Pick a color, then a symbol. The project keeps the image.")
                .font(tokens.ui(M.statusFont))
                .foregroundStyle(Color(tokens.soft))
                .fixedSize(horizontal: false, vertical: true)
            ProjectIconFlow(spacingX: M.swatchGap, spacingY: M.swatchGap) {
                ForEach(SidebarMetrics.namedColors, id: \.hex) { entry in
                    choice("color." + entry.name, title: entry.name, picked: color == entry.hex, enabled: enabled) {
                        Circle().fill(Color(nsColor: SidebarMetrics.iconColor(entry.hex)))
                            .frame(width: M.swatchIcon, height: M.swatchIcon)
                    } press: {
                        guard let displayed, displayed.target == target, model.symbolVisit == visit,
                              color != entry.hex else { return }
                        if let chosen {
                            model.pickSymbol(ProjectSymbol(name: chosen.name, color: entry.hex), in: project,
                                             target: displayed.target, generation: displayed.generation, visit: visit)
                        } else {
                            tint = entry.hex
                        }
                    }
                }
            }
            ProjectIconFlow(spacingX: M.swatchGap, spacingY: M.swatchGap) {
                ForEach(SidebarGroupLook.icons, id: \.1) { title, name in
                    choice("symbol." + name, title: title, picked: chosen?.name == name, enabled: enabled) {
                        Image(systemName: name).font(tokens.ui(M.pillMark, .medium))
                            .foregroundStyle(Color(nsColor: SidebarMetrics.iconColor(color)))
                    } press: {
                        guard let displayed, displayed.target == target, chosen?.name != name else { return }
                        model.pickSymbol(ProjectSymbol(name: name, color: color), in: project,
                                         target: displayed.target, generation: displayed.generation, visit: visit)
                    }
                }
            }
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : SettingsMetrics.offAlpha)
        .task(id: target) {
            displayed = nil
            guard let target, let generation = await target.mac.connection.chatActionGeneration, !Task.isCancelled else { return }
            displayed = (target, generation)
        }
        .onChange(of: target) {
            tint = nil
            model.endSymbolVisit()
        }
        .onChange(of: project.icon) {
            tint = nil
            model.reconcileSymbol(project.icon)
        }
        .onDisappear { model.endSymbolVisit() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard let window = note.object as? NSWindow, window === model.ground?.window else { return }
            tint = nil
            model.endSymbolVisit()
        }
    }

    private func choice<Face: View>(_ key: String, title: String, picked: Bool, enabled: Bool,
                                   @ViewBuilder face: () -> Face, press: @escaping () -> Void) -> some View {
        Button(action: press) {
            face()
                .frame(width: M.buttonHeight, height: M.buttonHeight)
                .background(RoundedRectangle(cornerRadius: M.buttonRadius).fill(picked ? tokens.pressShade : Color.clear))
                .innerRing(picked ? Color(tokens.accent) : Color.clear,
                           width: SettingsMetrics.cardOutlineOn, radius: M.buttonRadius)
                .contentShape(Rectangle())
        }
        .buttonStyle(AgentsAsDrawn())
        .focusable(enabled)
        .onKeyPress(.return) { press(); return .handled }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityValue(picked ? "Selected" : "")
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityIdentifier("project.icon." + key)
    }
}
