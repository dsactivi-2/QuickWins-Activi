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
