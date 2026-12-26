import Foundation
import QuickWinsCore
import Testing

@testable import QuickWinsApp

private struct Failure: LocalizedError {
    var errorDescription: String? { "Festplatte voll" }
}

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    calendar.date(
        from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

private func entry(
    _ createdAt: Date = date(24, 10), source: Source = .codex, project: String = "demo",
    summary: String = "Fertig", openItems: String = ""
) -> Entry {
    Entry(
        createdAt: createdAt, source: source, project: project, summary: summary,
        openItems: openItems)
}

@Test func eintraegeSindNachTagenGruppiert() {
    let late = entry(date(24, 23, 59))
    let early = entry(date(24, 0, 1))
    let next = entry(date(25, 0, 0))
    var deleted = entry(date(25, 9))
    deleted.deletedAt = date(25, 10)

    let days = DiaryDay.group([late, deleted, next, early], calendar: calendar)

    #expect(days.map(\.date) == [date(25, 0), date(24, 0)])
    #expect(days.map(\.entries) == [[next], [early, late]])
}

@Test func offenePunkteStehenEinzeln() {
    let item = entry(openItems: "- Test ergänzen\n\n  * Doku lesen \r\nminus-1 prüfen\n- \n*")
    #expect(item.openLines == ["Test ergänzen", "Doku lesen", "minus-1 prüfen"])
    #expect(
        DiaryDay(date: date(24, 0), entries: [item, entry()]).counts == ["2 Einträge", "3 offen"])
    #expect(DiaryDay(date: date(24, 0), entries: [entry()]).counts == ["1 Eintrag"])
}

@Test func offenePunkteNennenIhrProjekt() {
    let items = OpenItem.all(in: [
        entry(project: "Lager", openItems: "- Test ergänzen\nDoku lesen"), entry(),
        entry(project: " ", openItems: "Jana fragen"),
    ])
    #expect(items.map(\.text) == ["Test ergänzen", "Doku lesen", "Jana fragen"])
    #expect(items.map(\.project) == ["Lager", "Lager", "Ohne Projekt"])
    #expect(OpenItem.all(in: [entry()]).isEmpty)
}

@Test func sucheFindetAlleWoerterInAllenFeldern() {
    let item = entry(
        source: .claudeCode, project: "Lager", summary: "Größe geändert", openItems: "Jana fragen")
    #expect(item.matches("claude GRÖSSE jana"))
    #expect(item.matches("  lager "))
    #expect(!item.matches("Lager fehlt"))
}

@Test func datumIstDeutsch() throws {
    // Die Anzeige folgt der Zeitzone des Systems, also auch der Testwert.
    let date = try #require(
        Calendar(identifier: .gregorian).date(
            from: DateComponents(year: 2026, month: 12, day: 24, hour: 9, minute: 5)))
    #expect(date.fullTitle == "Donnerstag, 24. Dezember 2026")
    #expect(date.shortTitle == "Donnerstag, 24.")
    #expect(date.monthTitle == "Dezember 2026")
    #expect(date.timeTitle == "09:05")
}

@MainActor @Test func ladefehlerWirdGezeigtUndLaesstSichWiederholen() {
    let model = DiaryModel(load: { throw Failure() }, store: { _ in })
    #expect(model.failure == "Festplatte voll")
    #expect(model.days.isEmpty)
    model.newEntry()
    #expect(model.draft == nil, "Ein neuer Eintrag ließe sich nicht sichern")

    model.load = { [entry()] }
    model.reload()
    #expect(model.failure == nil)
    #expect(model.currentDay?.entries.count == 1)
    model.newEntry()
    #expect(model.draft != nil)
}

@MainActor @Test func sichernMarkiertAlsVonHandGeaendert() throws {
    var stored = entry(source: .claudeCode)
    let model = DiaryModel(load: { [stored] }, store: { stored = $0 })
    model.edit(stored)
    let draft = try #require(model.draft)
    draft.summary = "  Neu gefasst \n"
    model.save(draft, now: date(25, 8))

    #expect(model.draft == nil)
    #expect(stored.summary == "Neu gefasst")
    #expect(stored.isEditedByHand)
    #expect(stored.updatedAt == date(25, 8))
    #expect(stored.createdAt == date(24, 10))
    #expect(stored.source == .claudeCode)
}

@MainActor @Test func sichernOhneAenderungLaesstDenEintragUnberuehrt() throws {
    let model = DiaryModel(
        load: { [entry()] }, store: { _ in Issue.record("Es gab nichts zu speichern") })
    model.edit(model.days[0].entries[0])
    model.save(try #require(model.draft))
    #expect(model.draft == nil)
}

@MainActor @Test func leerzeichenAmRandSindKeineAenderung() throws {
    let item = entry(project: "demo ", summary: "Fertig\n", openItems: "Test")
    let model = DiaryModel(
        load: { [item] }, store: { _ in Issue.record("Es gab nichts zu speichern") })
    model.edit(item)
    var draft = try #require(model.draft)
    draft.project = " demo"
    draft.summary = " Fertig "
    draft.openItems = "Test\n\n"
    model.save(draft)
    #expect(model.draft == nil)

    // Jeder echte Text bleibt geschützt, auch ein einzelnes Zeichen oder ein Leerzeichen mittendrin.
    for text in ["Fertig.", "Fer tig", ""] {
        model.edit(item)
        draft = try #require(model.draft)
        draft.summary = text
        model.cancelDraft()
        #expect(draft.asksToDiscard, "Verwirft „\(text)“ ohne Rückfrage")
        model.draft = nil
    }
    model.edit(item)
    draft = try #require(model.draft)
    draft.project = "Lager"
    model.cancelDraft()
    #expect(draft.asksToDiscard, "Verwirft ein geändertes Projekt ohne Rückfrage")
}

@MainActor @Test func fehlerBeimSichernBehaeltDenText() throws {
    let model = DiaryModel(load: { [] }, store: { _ in throw Failure() })
    model.newEntry()
    let draft = try #require(model.draft)
    draft.summary = "Darf nicht verloren gehen"
    model.save(draft)

    #expect(model.draft === draft)
    #expect(draft.failure == "Festplatte voll")
    #expect(draft.summary == "Darf nicht verloren gehen")
}

@MainActor @Test func offenerEntwurfWirdNichtErsetzt() throws {
    let model = DiaryModel(load: { [entry()] }, store: { _ in })
    model.newEntry()
    let draft = try #require(model.draft)
    draft.summary = "Darf nicht verloren gehen"

    model.newEntry()
    #expect(model.draft === draft)
    model.edit(entry())
    #expect(model.draft === draft)
}

@MainActor @Test func abbrechenFragtNurBeiAenderungenNach() throws {
    let model = DiaryModel(load: { [entry()] }, store: { _ in })
    model.newEntry()
    model.cancelDraft()
    #expect(model.draft == nil)

    model.edit(entry())
    let draft = try #require(model.draft)
    draft.openItems = "Noch prüfen"
    model.cancelDraft()
    #expect(model.draft === draft)
    #expect(draft.asksToDiscard)
}

@MainActor @Test func neuerEintragBrauchtTextUndZeigtSeinenTag() throws {
    let model = SampleData.model([entry(date(1, 9))])
    model.searchText = "demo"
    model.newEntry()
    let draft = try #require(model.draft)
    draft.project = "Lager"
    draft.summary = " \n"
    #expect(!draft.canSave)

    draft.summary = "Regal beschriftet"
    model.save(draft)
    #expect(!model.isSearching)
    #expect(model.currentDay?.entries.map(\.summary) == ["Regal beschriftet"])
    #expect(model.currentDay?.entries.first?.source == .manual)
}

@MainActor @Test func gesicherterEintragBleibtNachWechselDerBeispieldaten() throws {
    let model = SampleData.model(SampleData.entries())
    for sample in [SampleData.model([]), SampleData.model([entry(date(1, 9))])] {
        let count = sample.days.count
        model.searchText = "wetterstation"
        model.show(sample)
        #expect(!model.isSearching)
        #expect(model.days.count == count)
        model.newEntry()
        let draft = try #require(model.draft)
        draft.summary = "Regal beschriftet"
        model.save(draft)
        #expect(model.currentDay?.entries.map(\.summary) == ["Regal beschriftet"])
    }
}

@MainActor @Test func unlesbaresTagebuchBehaeltDenOffenenEntwurf() throws {
    for isNew in [true, false] {
        let model = SampleData.model([entry()])
        if isNew { model.newEntry() } else { model.edit(entry()) }
        let draft = try #require(model.draft)
        draft.summary = "Darf nicht verloren gehen"

        model.show(SampleData.unreadable())
        model.save(draft)
        #expect(model.draft === draft)
        #expect(draft.summary == "Darf nicht verloren gehen")
        #expect(draft.failure == SampleData.UnreadableFile().errorDescription)

        model.show(SampleData.model([]))
        model.save(draft)
        #expect(model.draft == nil)
        #expect(model.days.flatMap(\.entries).map(\.summary) == ["Darf nicht verloren gehen"])
    }
}

@MainActor @Test func eintragGehoertZumTagDesBeginns() throws {
    var stored: Entry?
    let model = DiaryModel(load: { [] }, store: { stored = $0 })
    let draft = EntryDraft(entry(date(24, 23, 58), source: .manual, summary: ""), isNew: true)
    draft.summary = "Kurz vor Mitternacht begonnen"
    model.save(draft, now: date(25, 0, 5))
    #expect(stored?.createdAt == date(24, 23, 58))
    #expect(stored?.updatedAt == date(25, 0, 5))
}

@MainActor @Test func tagesseiteNenntDasJahr() {
    func subtitle(_ openItems: String) -> String {
        DayPage(
            day: DiaryDay(date: date(24, 0), entries: [entry(openItems: openItems)]), edit: { _ in }
        ).subtitle
    }
    #expect(subtitle("") == "2026 · 1 Eintrag")
    #expect(subtitle("a\nb") == "2026 · 1 Eintrag, 2 Punkte offen")
}
