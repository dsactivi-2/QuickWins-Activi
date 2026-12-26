import AppKit
import QuickWinsCore
import SwiftUI
import Testing

@testable import QuickWinsApp

@MainActor @Test func schriftenSindMitgeliefert() {
    Theme.registerFonts()
    for face in Theme.Face.allCases {
        #expect(NSFont(name: face.rawValue, size: 12) != nil, "\(face.rawValue) fehlt")
    }
}

@MainActor @Test func seiteBautAlleEintraegeAuf() {
    let entries = (0..<60).map { Entry(source: .codex, project: "p", summary: "Eintrag \($0)") }
    let page = NSHostingView(
        rootView: DayPage(day: DiaryDay(date: Date(), entries: entries), edit: { _ in }))
    page.frame = NSRect(x: 0, y: 0, width: 760, height: 480)
    page.layoutSubtreeIfNeeded()

    func probes(in view: NSView) -> Int {
        view.subviews.reduce(view is ScrollProbe.ProbeView ? 1 : 0) { $0 + probes(in: $1) }
    }
    // Eine Sonde je Eintrag und eine für die Seite. Fehlen welche, ist die Seitenhöhe nur geschätzt.
    #expect(probes(in: page) == 61)
}

private struct DiaryHost: View {
    let model: DiaryModel
    @FocusState private var isSearchFocused: Bool

    var body: some View { DiaryView(model: model, isSearchFocused: $isSearchFocused) }
}

/// Baut die Ansicht in einem unsichtbaren Fenster auf. Erst dann stehen die Seitenhöhen fest.
@MainActor private func hidden(_ view: some View, width: CGFloat, height: CGFloat) -> NSWindow {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: .borderless,
        backing: .buffered, defer: true)
    window.contentView = NSHostingView(rootView: view)
    window.setContentSize(NSSize(width: width, height: height))
    settle(window)
    return window
}

@MainActor private func settle(_ window: NSWindow) {
    window.contentView?.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
}

/// Alle Bildlaufbereiche außer der Tagesliste, von links nach rechts.
@MainActor private func scrollViews(_ window: NSWindow) -> [NSScrollView] {
    func all(in view: NSView) -> [NSScrollView] {
        ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap { all(in: $0) }
    }
    return all(in: window.contentView!)
        .filter { !($0.documentView is NSTableView) }
        .sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
}

@MainActor @Test func nochOffenStehtRechtsOderUnterDenEintraegen() {
    Theme.registerFonts()
    /// Breite der Einträge und Höhe ihrer ganzen Seite.
    func page(_ width: CGFloat, openItems: String) -> CGSize {
        let entry = Entry(source: .codex, project: "p", summary: "s", openItems: openItems)
        let host = DiaryHost(model: SampleData.model([entry]))
        let views = scrollViews(hidden(host, width: width, height: 720))
        #expect(views.count == 1)
        return CGSize(
            width: views.first?.frame.width ?? 0,
            height: views.first?.documentView?.frame.height ?? 0)
    }
    let wide = (with: page(1040, openItems: "Test"), without: page(1040, openItems: ""))
    #expect(wide.with.width == wide.without.width - 271, "breit: rechte Spalte mit Trennlinie")

    // So viele Punkte, dass die Seite höher wird als das Fenster.
    let many = String(repeating: "Test\n", count: 20)
    let narrow = (with: page(760, openItems: many), without: page(760, openItems: ""))
    #expect(narrow.with.width == narrow.without.width)
    #expect(narrow.with.height > narrow.without.height + 400, "schmal: unter den Einträgen")
}

@MainActor @Test func neueSeiteBeginntOben() {
    Theme.registerFonts()
    let entries = (0..<40).map { index in
        Entry(
            createdAt: Date(timeIntervalSince1970: index < 20 ? 0 : 200_000), source: .codex,
            project: "p", summary: "Eintrag \(index)", openItems: "Test\nTest")
    }
    let model = SampleData.model(entries)
    let window = hidden(DiaryHost(model: model), width: 1040, height: 720)

    func starts(_ change: () -> Void) {
        let before = scrollViews(window)
        #expect(before.count == 2)
        for view in before {
            view.contentView.scroll(to: CGPoint(x: 0, y: 300))
            #expect(view.contentView.bounds.minY == 300)
        }
        change()
        settle(window)
        let after = scrollViews(window)
        #expect(after.count == 2)
        for view in after {
            #expect(view.contentView.bounds.minY == -view.contentView.contentInsets.top)
        }
    }
    starts { model.selectedDay = model.days[1].date }
    starts { model.searchText = "Eintrag" }
    starts { model.searchText = "" }
}

@MainActor @Test func pos1UndEndeReichenBisZumRand() {
    let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    scrollView.automaticallyAdjustsContentInsets = false
    scrollView.contentInsets = NSEdgeInsets(top: 6, left: 0, bottom: 8, right: 0)
    let document = FlippedView(frame: NSRect(x: 0, y: 0, width: 300, height: 2000))
    scrollView.documentView = document
    let clip = scrollView.contentView
    let scroller = PageScroller()
    scroller.view = document

    #expect(scroller.scroll(.end) == .handled)
    #expect(clip.bounds.maxY == 2008)
    #expect(scroller.scroll(.home) == .handled)
    #expect(clip.bounds.minY == -6)
    document.setFrameSize(NSSize(width: 300, height: 50))
    #expect(scroller.scroll(.end) == .handled)
    #expect(clip.bounds.minY == -6, "kurze Seite bleibt oben")
}

@MainActor @Test func schreibmarkeHatDenAkzent() throws {
    func editors(in view: NSView) -> [NSTextView] {
        ((view as? NSTextView).map { [$0] } ?? []) + view.subviews.flatMap { editors(in: $0) }
    }
    let draft = EntryDraft(Entry(source: .manual, project: "", summary: ""), isNew: true)
    let editor = EntryEditor(model: SampleData.model([]), draft: draft)
    let found = editors(in: hidden(editor, width: 560, height: 480).contentView!)
    #expect(found.count == 2)
    // Je nach macOS weichen Farbraum und letzte Nachkommastelle ab, deshalb mit Toleranz.
    let accent = try #require(NSColor(Theme.accent).usingColorSpace(.sRGB))
    for view in found {
        let color = try #require(view.insertionPointColor.usingColorSpace(.sRGB))
        #expect(abs(color.redComponent - accent.redComponent) < 0.002)
        #expect(abs(color.greenComponent - accent.greenComponent) < 0.002)
        #expect(abs(color.blueComponent - accent.blueComponent) < 0.002)
        #expect(abs(color.alphaComponent - accent.alphaComponent) < 0.002)
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor @Test func eintragImFokusRuecktInsBild() {
    let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    let document = FlippedView(frame: NSRect(x: 0, y: 0, width: 300, height: 2000))
    scrollView.documentView = document
    let clip = scrollView.contentView

    func reveal(y: CGFloat, height: CGFloat) -> CGFloat {
        let row = NSView(frame: NSRect(x: 0, y: y, width: 300, height: height))
        document.addSubview(row)
        let scroller = PageScroller()
        scroller.view = row
        scroller.reveal()
        return clip.bounds.minY
    }
    let space = Theme.square / 2
    let visible = clip.bounds.height
    #expect(reveal(y: 500, height: 50) == 550 + space - visible, "darunter: ganz sichtbar")
    #expect(reveal(y: 520, height: 20) == 550 + space - visible, "schon sichtbar: bleibt stehen")
    #expect(reveal(y: 800, height: 900) == 800 - space, "höher als die Seite: Anfang")
    #expect(reveal(y: 100, height: 50) == 100 - space, "darüber: ganz sichtbar")
}

@MainActor @Test func langeFehlermeldungImFormularBrichtUm() {
    Theme.registerFonts()
    /// Kleinste Höhe, auf die ein Blatt das Formular zusammendrückt.
    func height(_ failure: String) -> CGFloat {
        let draft = EntryDraft(Entry(source: .manual, project: "", summary: ""), isNew: true)
        draft.failure = failure
        let editor = EntryEditor(model: SampleData.model([]), draft: draft)
        return NSHostingController(rootView: editor).sizeThatFits(in: .zero).height
    }
    let line = height("Voll.")
    let example = height(SampleData.UnreadableFile().localizedDescription)
    let long = height(String(repeating: "Das Laufwerk antwortet nicht. ", count: 10))
    #expect(example > line)
    #expect(long > example)
}
