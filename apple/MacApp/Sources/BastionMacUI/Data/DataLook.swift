import AppKit
import BastionKit
import SwiftUI

/// The web's Data kit, using the current dock theme and the owner's code face.
@MainActor
enum DataLook {
    static var work: Color { Color(Theme.style.sheet) }
    static var text: Color { Color(Theme.style.text) }
    static var soft: Color { Color(Theme.style.soft) }
    static var mute: Color { Color(RGB.mix(Theme.style.soft, Theme.style.window, 0.84)) }
    static var faint: Color { Color(Theme.style.faint) }
    static var line: Color { Theme.style.lineShade }
    static var raised: Color { Color(Theme.style.raised) }
    static var wash: Color { Theme.style.tintShade }
    static var selected: Color { Theme.style.pressShade }
    static var green: Color { Color(DashboardLook.green) }
    static var amber: Color { Color(DashboardLook.amber) }
    static var red: Color { Color(DashboardLook.red) }

    static func ui(_ size: CGFloat = 12.5, _ weight: NSFont.Weight = .regular) -> Font {
        Theme.style.ui(size, weight)
    }

    static func mono(_ size: CGFloat = 12) -> Font { Theme.style.mono(size) }

    static let sidebar: CGFloat = 236
    static let header: CGFloat = 48
    static let row: CGFloat = 28
    static let column: CGFloat = 150
    static let homeColumns: [CGFloat] = [216, 168, 116, 168, 196, 268]

    static func inspector(_ width: CGFloat) -> CGFloat {
        width >= 1400 ? 392 : width >= 1000 ? 352 : 300
    }
}

extension View {
    func dataProductionFrame(_ tag: BNDataTag?, cornerRadius: CGFloat) -> some View {
        overlay {
            if tag == .production {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(DataLook.red, lineWidth: 2)
                    .allowsHitTesting(false)
                    .accessibilityLabel("Production connection")
                    .accessibilityIdentifier("data.production")
            }
        }
    }
}

struct DataTagMark: View {
    let tag: BNDataTag

    static func name(_ tag: BNDataTag) -> String {
        switch tag {
        case .local: "Local"
        case .remote: "Remote"
        case .production: "Production"
        case .unspecified: "All"
        case .UNRECOGNIZED: "Unknown"
        }
    }

    private var color: Color {
        switch tag {
        case .local: DataLook.green
        case .remote: DataLook.amber
        case .production: DataLook.red
        default: DataLook.mute
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
                .background(Circle().fill(color.opacity(tag == .production ? 0.16 : 0)).padding(-3))
            Text(Self.name(tag)).font(DataLook.ui(11.5))
                .foregroundStyle(tag == .production ? DataLook.red : DataLook.soft)
        }
        .lineLimit(1)
    }
}

struct DataSourceLabel: View {
    let connection: BNDataConnection

    static func source(_ source: BNDataSource) -> String {
        source.key.isEmpty ? source.path : "\(source.path) · \(source.key)"
    }

    var body: some View {
        if let source = connection.sources.first {
            HStack(spacing: 5) {
                Text(verbatim: Self.source(source)).lineLimit(1)
                if connection.sources.count > 1 {
                    Text("+ \(connection.sources.count - 1) more").font(DataLook.ui(11.5)).fixedSize()
                }
            }
            .font(DataLook.mono()).foregroundStyle(DataLook.mute)
        }
    }
}

struct DataSearchField: View {
    let prompt: String
    @Binding var text: String
    var connectionLayout: PageLayout?
    var focusRequest: Binding<Bool>? = nil
    @State private var expanded = false
    @FocusState private var focused: Bool

    var body: some View {
        if connectionLayout == .notion, !expanded, text.isEmpty {
            Button { expanded = true } label: {
                Image(systemName: "magnifyingglass").foregroundStyle(DataLook.soft)
                    .frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .accessibilityLabel("Search the connections").help("Search the connections")
            .accessibilityIdentifier("data.connections.search")
        } else if connectionLayout != nil {
            field.frame(width: 200)
                .onAppear { if expanded { focused = true } }
                .onChange(of: focused) { _, value in expanded = value }
                .onExitCommand {
                    text = ""
                    if connectionLayout == .notion { expanded = false }
                }
        } else {
            field
        }
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(DataLook.mute).accessibilityHidden(true)
            TextField(connectionLayout == nil ? prompt : "Filter connections", text: $text,
                      prompt: Text(connectionLayout == .notion ? "Search" : prompt).foregroundStyle(DataLook.mute))
                .textFieldStyle(.plain).focused($focused)
                .onChange(of: focusRequest?.wrappedValue, initial: true) { _, requested in
                    guard requested == true else { return }
                    focused = true
                    focusRequest?.wrappedValue = false
                }
            if !text.isEmpty {
                Button {
                    if connectionLayout != nil { focused = true }
                    text = ""
                } label: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(DataLook.mute).accessibilityLabel("Clear filter").help("Clear filter")
            }
        }
        .font(DataLook.ui(13)).padding(.horizontal, 10).frame(height: 32)
        .background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
        .overlay { if focused { RoundedRectangle(cornerRadius: 8).strokeBorder(DataLook.faint) } }
    }
}

struct DataSegment: View {
    let title: String
    let selected: Bool
    var height: CGFloat = 24
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title).monospacedDigit().fixedSize()
                .foregroundStyle(selected || hovered ? DataLook.text : DataLook.mute)
                .padding(.horizontal, 10).frame(height: height)
                .background(DataLook.text.opacity(selected ? 0.11 : hovered ? 0.04 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
