import AppKit

// Part 22, card A2203 (CONTRACTS-22.md section 2.3). The looks the status bar
// draws, in the web's order (testing-ui/app/variants/statusbar/catalog.ts
// `styles`, index.tsx `looks`). Settings → Status bar → Style lists them.
// A look is one file of this folder and one line here; card A2204 adds the
// last ten after Instrument.

@MainActor
enum StatusBarLooks {
    static let all: [any StatusBarDrawing] = [
        ClassicBar(),
        QuietBar(),
        HairlineBar(),
        IslandsBar(),
        PowerlineBar(),
        MetersBar(),
        RingsBar(),
        TmuxBar(),
        ChipsBar(),
        InstrumentBar(),
        TimingBar(),
        GlassBar(),
        PulseBar(),
        BreadcrumbBar(),
        SentenceBar(),
        IconsBar(),
        MoodBar(),
        MenuBarBar(),
        UnfoldBar(),
        WellBar(),
    ]

    /// The look `id`; Classic for a look this app does not know.
    static func look(_ id: String) -> any StatusBarDrawing {
        all.first { $0.style.id == id } ?? all[0]
    }
}
