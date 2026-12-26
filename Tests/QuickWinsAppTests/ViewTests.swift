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

/// Alle Ansichten unterhalb von `view`, die `Kind` sind.
@MainActor private func subviews<Kind: NSView>(_ kind: Kind.Type, in view: NSView) -> [Kind] {
    ((view as? Kind).map { [$0] } ?? []) + view.subviews.flatMap { subviews(kind, in: $0) }
}

@MainActor @Test func seiteBautAlleGezeigtenEintraegeAuf() async throws {
    let diary = try await TestDiary(
        (0..<60).map { Entry(source: .codex, project: "p", summary: "Eintrag \($0)") })
    let page = DayPage(model: diary.model, day: try #require(diary.model.currentDay))
    // Eine Sonde je Eintrag, eine für die Seite, eine für „Weitere anzeigen“. Fehlen
    // welche, ist die Seitenhöhe nur geschätzt.
    let window = hidden(page, width: 760, height: 480)
    #expect(subviews(ScrollProbe.ProbeView.self, in: window.contentView!).count == 52)
    diary.model.showMore()
    settle(window)
    #expect(subviews(ScrollProbe.ProbeView.self, in: window.contentView!).count == 61)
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
    subviews(NSScrollView.self, in: window.contentView!)
        .filter { !($0.documentView is NSTableView) }
        .sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
}

@MainActor @Test func nochOffenStehtRechtsOderUnterDenEintraegen() async throws {
    Theme.registerFonts()
    /// Breite der Einträge und Höhe ihrer ganzen Seite.
    func page(_ width: CGFloat, openItems: String) async throws -> CGSize {
        let entry = Entry(source: .codex, project: "p", summary: "s", openItems: openItems)
        let host = DiaryHost(model: try await TestDiary([entry]).model)
        let views = scrollViews(hidden(host, width: width, height: 720))
        #expect(views.count == 1)
        return CGSize(
            width: views.first?.frame.width ?? 0,
            height: views.first?.documentView?.frame.height ?? 0)
    }
    let wide = (
        with: try await page(1040, openItems: "Test"),
        without: try await page(1040, openItems: "")
    )
    #expect(wide.with.width == wide.without.width - 271, "breit: rechte Spalte mit Trennlinie")

    // So viele Punkte, dass die Seite höher wird als das Fenster.
    let many = String(repeating: "Test\n", count: 20)
    let narrow = (
        with: try await page(760, openItems: many), without: try await page(760, openItems: "")
    )
    #expect(narrow.with.width == narrow.without.width)
    #expect(narrow.with.height > narrow.without.height + 400, "schmal: unter den Einträgen")
}

@MainActor @Test func neueSeiteBeginntOben() async throws {
    Theme.registerFonts()
    let entries = (0..<40).map { index in
        Entry(
            createdAt: Date(timeIntervalSince1970: index < 20 ? 0 : 200_000), source: .codex,
            project: "p", summary: "Eintrag \(index)", openItems: "Test\nTest")
    }
    let model = try await TestDiary(entries).model
    let window = hidden(DiaryHost(model: model), width: 1040, height: 720)

    func starts(_ change: () async throws -> Void) async rethrows {
        let before = scrollViews(window)
        #expect(before.count == 2)
        for view in before {
            view.contentView.scroll(to: CGPoint(x: 0, y: 300))
            #expect(view.contentView.bounds.minY == 300)
        }
        try await change()
        settle(window)
        let after = scrollViews(window)
        #expect(after.count == 2)
        for view in after {
            #expect(view.contentView.bounds.minY == -view.contentView.contentInsets.top)
        }
    }
    await starts { model.selectedDay = model.diary.days[1].date }
    try await starts {
        model.filter.text = "Eintrag"
        try await eventually { model.hits != nil }
    }
    await starts { model.filter.text = "" }
}

@MainActor @Test func neuesVonAnderenProgrammenBewegtDieSeiteNicht() async throws {
    let day = Date(timeIntervalSince1970: 0)
    let entries = (0..<20).map {
        Entry(
            createdAt: day + Double($0), source: .codex, project: "p", summary: "Eintrag \($0)")
    }
    let diary = try await TestDiary(entries)
    let window = hidden(DiaryHost(model: diary.model), width: 1040, height: 720)
    let page = try #require(scrollViews(window).first)
    page.contentView.scroll(to: CGPoint(x: 0, y: 300))
    let height = try #require(page.documentView).frame.height

    try diary.store.upsert(
        Entry(createdAt: day + 30, source: .pi, project: "p", summary: "vom Agenten"))
    await diary.model.refresh()
    settle(window)
    #expect(scrollViews(window).first === page)
    #expect(try #require(page.documentView).frame.height > height)
    #expect(page.contentView.bounds.minY == 300)
}

@MainActor @Test func fokusSpringtNachLoeschenUndNachladen() async throws {
    let day = Date(timeIntervalSince1970: 0)
    let entries = (0..<60).map {
        Entry(
            createdAt: day + Double($0), source: .codex, project: "p", summary: "Eintrag \($0)")
    }
    let diary = try await TestDiary(entries)
    let model = diary.model
    let window = hidden(DiaryHost(model: model), width: 1040, height: 720)
    let page = try #require(scrollViews(window).first).contentView
    /// Oberer Rand des Eintrags im sichtbaren Bereich.
    func top(_ index: Int) -> CGFloat {
        let rows = subviews(ScrollProbe.ProbeView.self, in: page)
            .map { $0.convert($0.bounds, to: page) }.sorted { $0.minY < $1.minY }
        // Vorn steht die Sonde der Seite selbst.
        return rows[index + 1].minY - page.bounds.minY
    }
    let visible = 0..<page.bounds.height

    model.showMore()
    #expect(model.focusRequest == entries[50].id)
    try await eventually {
        settle(window)
        return model.focusRequest == nil && visible.contains(top(50))
    }
    await model.delete(entries[0])
    #expect(model.focusRequest == entries[1].id)
    try await eventually {
        settle(window)
        return model.focusRequest == nil && visible.contains(top(0))
    }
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

@MainActor @Test func schreibmarkeHatDenAkzent() async throws {
    let draft = EntryDraft(Entry(source: .manual, project: "", summary: ""), isNew: true)
    let editor = EntryEditor(model: try await TestDiary().model, draft: draft, maxHeight: 480)
    let found = subviews(
        NSTextView.self, in: hidden(editor, width: 560, height: 480).contentView!)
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

@MainActor @Test func formularBleibtMitLangerMeldungImFenster() async throws {
    Theme.registerFonts()
    let model = try await TestDiary().model
    for length in [0, 5, 300, 3_000] {
        let draft = EntryDraft(Entry(source: .manual, project: "", summary: ""), isNew: true)
        let text = String(repeating: "Das Laufwerk antwortet nicht. ", count: 100)
        if length > 0 { draft.failure = String(text.prefix(length)) }
        for height: CGFloat in [480, 720] {
            let editor = EntryEditor(model: model, draft: draft, maxHeight: height)
            let size = NSHostingController(rootView: editor).sizeThatFits(
                in: CGSize(width: 560, height: CGFloat.infinity))
            #expect(size.height <= height, "\(length) Zeichen")
            // Ohne Meldung passt alles ohne Blättern, sobald das Fenster hoch genug ist.
            if height == 720 && length == 0 { #expect(size.height > 480) }
        }
    }
}

/// Geöffnetes Fenster, das niemand sieht. Formular und Rückfragen zeigt macOS nur an einem solchen.
private final class OpenWindow: NSWindow {
    init(_ view: some View) {
        super.init(
            contentRect: NSRect(x: -20_000, y: -20_000, width: 1040, height: 720),
            styleMask: .borderless, backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        alphaValue = 0
        contentView = NSHostingView(rootView: view)
        orderBack(nil)
        settle(self)
    }

    override func beginSheet(
        _ sheet: NSWindow, completionHandler: ((NSApplication.ModalResponse) -> Void)? = nil
    ) {
        sheet.alphaValue = 0
        super.beginSheet(sheet, completionHandler: completionHandler)
    }

    func press(_ key: String, code: UInt16) throws {
        sendEvent(
            try #require(
                .keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: windowNumber, context: nil, characters: key,
                    charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)))
        settle(self)
    }

    /// Klickt so weit links der unteren rechten Ecke des ersten Eintrags.
    func clickRow(fromRight distance: CGFloat) throws {
        let row = try #require(
            subviews(ScrollProbe.ProbeView.self, in: contentView!)
                .map { $0.convert($0.bounds, to: nil) }.min { $0.height < $1.height })
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            sendEvent(
                try #require(
                    .mouseEvent(
                        with: type, location: NSPoint(x: row.maxX - distance, y: row.minY + 8),
                        modifierFlags: [], timestamp: 0, windowNumber: windowNumber, context: nil,
                        eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        settle(self)
    }

    /// Drückt einen Knopf der offenen Rückfrage.
    func answer(_ title: String) throws {
        let sheet = try #require(attachedSheet?.contentView, "Es kam keine Rückfrage")
        let button = subviews(NSButton.self, in: sheet).first { $0.title == title }
        try #require(button).performClick(nil)
        settle(self)
    }
}

@MainActor @Test(arguments: [true, false])
func loeschenFragtImmerNach(mitTaste: Bool) async throws {
    let diary = try await TestDiary([Entry(source: .codex, project: "p", summary: "Eintrag")])
    let model = diary.model
    let entry = try #require(model.currentDay?.entries.first)
    let window = OpenWindow(DiaryHost(model: model))
    defer { window.close() }
    func delete() async throws {
        if mitTaste {
            model.focusRequest = entry.id
            settle(window)
            try window.press("\u{7F}", code: 51)
        } else {
            try window.clickRow(fromRight: 20)
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(try diary.store.list().count == 1, "gelöscht ohne Antwort")
    }

    try await delete()
    try window.answer("Abbrechen")
    #expect(model.deletion == nil)
    try await delete()
    try window.answer("Löschen (⌘D)")
    try await eventually { model.diary.days.isEmpty }
    #expect(try diary.store.list().isEmpty)
}

@MainActor @Test(arguments: [true, false])
func bearbeitenOeffnetDasFormular(mitTaste: Bool) async throws {
    let diary = try await TestDiary([Entry(source: .codex, project: "p", summary: "Eintrag")])
    let model = diary.model
    let entry = try #require(model.currentDay?.entries.first)
    let window = OpenWindow(DiaryHost(model: model))
    defer { window.close() }
    if mitTaste {
        model.focusRequest = entry.id
        settle(window)
        try window.press("\r", code: 36)
    } else {
        try window.clickRow(fromRight: 100)
    }
    #expect(model.draft?.original == entry)
    let sheet = try #require(window.attachedSheet?.contentView)
    #expect(subviews(NSTextView.self, in: sheet).contains { $0.string == "Eintrag" })
}
