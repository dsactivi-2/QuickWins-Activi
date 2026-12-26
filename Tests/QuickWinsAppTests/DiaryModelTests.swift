import Foundation
import QuickWinsCore
import Testing

@testable import QuickWinsApp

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

@Test func filterVerbindetWoerterProjektUndQuelle() {
    let item = entry(source: .codex, project: "Lager", summary: "Regal beschriftet")
    #expect(!EntryFilter(text: " \n").isActive)
    #expect(EntryFilter(project: "Lager").isActive)
    #expect(EntryFilter(source: .codex).isActive)
    #expect(EntryFilter(text: "regal", project: "Lager", source: .codex).matches(item))
    #expect(!EntryFilter(text: "tisch", project: "Lager", source: .codex).matches(item))
    #expect(!EntryFilter(project: "Lag").matches(item))
    #expect(!EntryFilter(source: .pi).matches(item))
    #expect(EntryFilter(project: "Ohne Projekt").matches(entry(project: " ")))
    #expect(
        EntryFilter(text: " regal ", project: "Lager", source: .codex).title
            == "Suche nach „regal“, Projekt Lager, Quelle Codex")
}

@MainActor @Test func sucheUndFilterZeigenTreffer() async throws {
    let diary = try await TestDiary([
        entry(date(1, 9), source: .codex, project: "Lager", summary: "Regal"),
        entry(date(2, 9), source: .pi, project: "Lager", summary: "Tisch"),
        entry(date(3, 9), source: .pi, project: "", summary: "Regal"),
    ])
    let model = diary.model
    #expect(model.diary.projects == ["Lager", "Ohne Projekt"])
    #expect(model.diary.sources == [.codex, .pi])

    model.filter.text = "regal"
    try await eventually { model.hits?.entries.count == 2 }
    model.filter.project = "Lager"
    try await eventually { model.hits?.entries.count == 1 }
    model.filter.text = ""
    try await eventually { model.hits?.entries.count == 2 }
    model.filter.source = .pi
    try await eventually { model.hits?.entries.map(\.summary) == ["Tisch"] }

    // Neues von anderen Programmen erscheint auch in den Treffern.
    try diary.store.upsert(entry(date(2, 10), source: .pi, project: "Lager", summary: "Stuhl"))
    await model.refresh()
    try await eventually { model.hits?.entries.map(\.summary) == ["Tisch", "Stuhl"] }

    model.open(model.diary.days[2].date)
    #expect(model.hits == nil && !model.filter.isActive)
    #expect(model.currentDay?.entries.map(\.summary) == ["Regal"])
}

@MainActor @Test func nurDieLetzteEingabeZaehlt() async throws {
    let diary = try await TestDiary([entry(summary: "Regal"), entry(summary: "Tisch")])
    let model = diary.model
    for text in ["r", "re", "reg", "tisch"] { model.filter.text = text }
    #expect(model.hits == nil, "Beim Tippen wartet die Suche kurz")
    try await eventually { model.hits != nil }
    #expect(model.hits?.filter.text == "tisch")
    #expect(model.hits?.entries.map(\.summary) == ["Tisch"])
    model.filter.text = "regal"
    model.filter.text = ""
    try await Task.sleep(for: .milliseconds(400))
    #expect(model.hits == nil, "Eine abgebrochene Suche darf nicht nachträglich erscheinen")
}

@MainActor @Test func seiteZeigtHoechstensFuenfzigUndLaedtNach() async throws {
    let diary = try await TestDiary(
        (0..<120).map { entry(date(24, 10, $0 / 2), summary: "Eintrag \($0)") })
    let model = diary.model
    func shown() -> [Entry] { model.shown.flatMap(\.entries) }
    #expect(shown().count == 50)

    model.filter.text = "Eintrag"
    try await eventually { model.hits?.entries.count == 120 }
    #expect(shown().count == 50)
    model.showMore()
    #expect(shown().count == 100)
    #expect(model.focusRequest == shown()[50].id, "Der Fokus geht auf den ersten neuen Eintrag")

    // Ein neuer Eintrag davor verdrängt den letzten gezeigten nicht.
    let last = try #require(shown().last)
    try diary.store.upsert(entry(date(25, 8), summary: "Eintrag neu"))
    await model.refresh()
    try await eventually { model.hits?.entries.count == 121 }
    #expect(shown().last == last)

    model.filter = EntryFilter()
    #expect(shown().count == 50)
}

@Test func obergrenzeTrenntAuchInnerhalbEinesTages() {
    let days = [
        DiaryDay(date: date(25, 0), entries: [entry(), entry()]),
        DiaryDay(date: date(24, 0), entries: [entry(), entry()]),
    ]
    #expect(days.limited(to: 1).map(\.entries.count) == [1])
    #expect(days.limited(to: 2).map(\.entries.count) == [2])
    #expect(days.limited(to: 3).map(\.entries.count) == [2, 1])
    #expect(days.limited(to: 9) == days)
}

@MainActor @Test func neuesVonAnderenProgrammenLaesstAuswahlUndFormularStehen() async throws {
    let first = entry(date(1, 9), project: "Lager", summary: "alt")
    let diary = try await TestDiary([first, entry(date(3, 9))])
    let model = diary.model
    #expect(model.selectedDay == model.diary.days[0].date)
    model.open(model.diary.days[1].date)
    let selected = model.selectedDay
    model.edit(first)
    let draft = try #require(model.draft)
    draft.summary = "Darf nicht verloren gehen"

    try diary.store.upsert(entry(date(25, 9), source: .pi, project: "neu"))
    var changed = first
    changed.project = "Keller"
    try diary.store.update(changed)
    let version = model.diary.version
    await model.refresh()

    #expect(model.diary.version > version)
    #expect(model.diary.days.count == 3)
    #expect(model.diary.projects == ["demo", "Keller", "neu"])
    #expect(model.selectedDay == selected)
    #expect(model.currentDay?.entries.map(\.project) == ["Keller"])
    #expect(model.draft === draft)
    #expect(draft.summary == "Darf nicht verloren gehen")

    let unchanged = model.diary.version
    await model.refresh()
    #expect(model.diary.version == unchanged, "Ohne Änderung bleibt die Anzeige in Ruhe")
}

@MainActor @Test func appFolgtDerDateiVonSelbst() async throws {
    let diary = try await TestDiary()
    let following = Task { await diary.model.follow() }
    defer { following.cancel() }
    try diary.store.upsert(entry(summary: "vom Agenten"))
    try await eventually { diary.model.currentDay?.entries.map(\.summary) == ["vom Agenten"] }
    try diary.store.delete(diary.model.diary.days[0].entries[0].id)
    try await eventually { diary.model.diary.days.isEmpty }
}

@MainActor @Test(arguments: [true, false])
func wiederhergestelltesTagebuchWirdGanzGelesen(sameFile: Bool) async throws {
    let diary = try await TestDiary([entry(summary: "eins")])
    let backup = diary.folder.appending(path: "sicherung.sqlite")
    try FileManager.default.copyItem(at: diary.url, to: backup)
    try diary.store.upsert(entry(summary: "zwei"))
    await diary.model.refresh()
    #expect(diary.model.currentDay?.entries.count == 2)

    if sameFile {
        // Gleiche Datei, alter Inhalt.
        let content = try Data(contentsOf: backup)
        let handle = try FileHandle(forWritingTo: diary.url)
        try handle.write(contentsOf: content)
        try handle.truncate(atOffset: UInt64(content.count))
        try handle.close()
    } else {
        _ = try FileManager.default.replaceItemAt(diary.url, withItemAt: backup)
    }
    await diary.model.refresh()
    #expect(diary.model.currentDay?.entries.map(\.summary) == ["eins"])
    try await write("drei", in: diary.model)
    #expect(try Store(url: diary.url).list().count == 2, "Geschrieben wird in die neue Datei")
}

/// Legt einen Eintrag über das Formular an.
@MainActor @discardableResult
private func write(_ summary: String, in model: DiaryModel) async throws -> EntryDraft {
    model.newEntry()
    let draft = try #require(model.draft)
    draft.summary = summary
    await model.save(draft)
    return draft
}

@MainActor @Test func ladefehlerWirdGezeigtUndLaesstSichWiederholen() async throws {
    let diary = try await TestDiary([entry()])
    let model = diary.model
    let aside = diary.folder.appending(path: "beiseite.sqlite")

    try FileManager.default.moveItem(at: diary.url, to: aside)
    await model.refresh()
    #expect(try #require(model.failure).contains("fehlt"))
    #expect(model.diary.days.isEmpty)
    #expect(!model.isReading)
    #expect(!FileManager.default.fileExists(atPath: diary.url.path), "Kein leerer Ersatz")
    model.newEntry()
    #expect(model.draft == nil, "Ein neuer Eintrag ließe sich nicht sichern")

    try diary.damage()
    await model.refresh()
    #expect(try #require(model.failure).hasPrefix("Das Tagebuch ist beschädigt, gesperrt"))

    try FileManager.default.removeItem(at: diary.url)
    try FileManager.default.moveItem(at: aside, to: diary.url)
    await model.refresh()
    #expect(model.failure == nil)
    #expect(model.currentDay?.entries.count == 1)
    model.newEntry()
    #expect(model.draft != nil)
}

@MainActor @Test func sichernMarkiertAlsVonHandGeaendert() async throws {
    let original = entry(source: .claudeCode)
    let diary = try await TestDiary([original])
    diary.model.edit(original)
    let draft = try #require(diary.model.draft)
    draft.summary = "  Neu gefasst \n"
    await diary.model.save(draft)

    #expect(diary.model.draft == nil)
    let stored = try #require(try diary.store.get(original.id))
    #expect(stored.summary == "Neu gefasst")
    #expect(stored.isEditedByHand)
    #expect(stored.updatedAt > original.updatedAt)
    #expect(stored.createdAt == original.createdAt)
    #expect(stored.source == .claudeCode)
    #expect(diary.model.currentDay?.entries == [stored])
}

@MainActor @Test func geheimnisseKommenNichtInsTagebuch() async throws {
    let secret = "ghp_" + String(repeating: "a1B2", count: 9)
    let diary = try await TestDiary([entry(summary: "bleibt")])
    func check() throws {
        for file in try FileManager.default.contentsOfDirectory(
            at: diary.folder, includingPropertiesForKeys: nil)
        {
            #expect(try Data(contentsOf: file).range(of: Data(secret.utf8)) == nil)
        }
    }
    func fill(_ draft: EntryDraft) {
        draft.project = "Projekt \(secret)"
        draft.summary = "Zugang \(secret)"
        draft.openItems = "\(secret) tauschen"
    }
    diary.model.newEntry()
    var draft = try #require(diary.model.draft)
    fill(draft)
    await diary.model.save(draft)
    #expect(try diary.store.list().count == 1)
    #expect(draft.failure?.contains(secret) == false)
    await diary.model.save(draft)
    #expect(diary.model.draft == nil)
    #expect(try diary.store.list().count == 2)
    try check()

    diary.model.edit(try #require(try diary.store.list().last))
    draft = try #require(diary.model.draft)
    fill(draft)
    await diary.model.save(draft)
    await diary.model.save(draft)
    #expect(diary.model.draft == nil)
    try check()
}

@MainActor @Test func filterSpeichertErstNachHinweis() async throws {
    for field in [\EntryDraft.project, \.summary, \.openItems] {
        let diary = try await TestDiary()
        let model = diary.model
        let typed = " Besprechung zum Passwort: Freitag um 10 Uhr"
        model.newEntry()
        let draft = try #require(model.draft)
        draft.summary = "Fertig"
        draft[keyPath: field] = typed

        await model.save(draft)
        #expect(model.draft === draft && !draft.isSaving)
        #expect(draft[keyPath: field] == typed)
        #expect(try diary.store.list().isEmpty)
        let notice = try #require(draft.failure)
        #expect(notice.contains("„Besprechung zum Passwort: [ENTFERNT] um 10 Uhr“"))
        #expect(!notice.contains("Freitag"))

        // Anderer Text wird neu geprüft, auch wenn er gefiltert gleich aussieht.
        draft[keyPath: field] = "Besprechung zum Passwort: Montag um 10 Uhr"
        await model.save(draft)
        #expect(try diary.store.list().isEmpty)
        #expect(draft.failure == notice)

        await model.save(draft)
        #expect(model.draft == nil)
        let saved = EntryDraft(try #require(try diary.store.list().first), isNew: false)
        #expect(saved[keyPath: field] == "Besprechung zum Passwort: [ENTFERNT] um 10 Uhr")

        // Schon gefilterter Text ändert sich nicht mehr, dann gibt es auch keinen Hinweis.
        model.edit(saved.original)
        let second = try #require(model.draft)
        second.summary += " und mehr"
        await model.save(second)
        #expect(model.draft == nil)
    }
}

@MainActor @Test func umformulierterTextWirdUnveraendertGespeichert() async throws {
    let diary = try await TestDiary()
    diary.model.newEntry()
    let draft = try #require(diary.model.draft)
    draft.summary = "Passwort: Freitag"
    await diary.model.save(draft)
    #expect(draft.failure != nil)
    draft.summary = "Am Freitag über das Passwort gesprochen"
    await diary.model.save(draft)
    #expect(diary.model.draft == nil)
    #expect(
        try diary.store.list().map(\.summary) == ["Am Freitag über das Passwort gesprochen"])
}

@MainActor @Test func sichernOhneAenderungLaesstDenEintragUnberuehrt() async throws {
    let item = entry(project: "demo ", summary: "Fertig\n", openItems: "Test")
    let diary = try await TestDiary([item])
    let model = diary.model
    model.edit(item)
    await model.save(try #require(model.draft))
    #expect(model.draft == nil)

    // Leerzeichen am Rand allein sind keine Änderung.
    model.edit(item)
    var draft = try #require(model.draft)
    draft.project = " demo"
    draft.summary = " Fertig "
    draft.openItems = "Test\n\n"
    await model.save(draft)
    #expect(model.draft == nil)
    #expect(try diary.store.get(item.id) == item)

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

@MainActor @Test(arguments: [true, false])
func fehlerBeimSichernBehaeltDenText(isNew: Bool) async throws {
    let item = entry()
    let diary = try await TestDiary([item])
    let model = diary.model
    if isNew { model.newEntry() } else { model.edit(item) }
    let draft = try #require(model.draft)
    draft.summary = "Darf nicht verloren gehen"

    let aside = diary.folder.appending(path: "beiseite.sqlite")
    try FileManager.default.moveItem(at: diary.url, to: aside)
    await model.refresh()
    await model.save(draft)
    #expect(model.draft === draft)
    #expect(!draft.isSaving)
    #expect(draft.summary == "Darf nicht verloren gehen")
    #expect(try #require(draft.failure).contains("fehlt"))

    try FileManager.default.moveItem(at: aside, to: diary.url)
    await model.save(draft)
    #expect(model.draft == nil)
    #expect(model.failure == nil)
    #expect(
        try Store(url: diary.url).list().map(\.summary).contains("Darf nicht verloren gehen"))
}

@MainActor @Test(arguments: [true, false])
func gleichzeitigGeaenderterEintragBehaeltBeideFassungen(deleted: Bool) async throws {
    let original = Entry(
        createdAt: date(24, 10), source: .codex, sessionID: "s", project: "demo", summary: "alt")
    let diary = try await TestDiary([original])
    let model = diary.model
    model.edit(original)
    let draft = try #require(model.draft)
    draft.summary = "meine Fassung"

    if deleted {
        try diary.store.delete(original.id)
    } else {
        var other = original
        other.summary = "andere Fassung"
        try diary.store.upsert(other)
    }
    await model.save(draft)
    #expect(model.draft === draft)
    #expect(try #require(draft.failure).contains(deleted ? "gelöscht" : "geändert"))
    #expect(draft.isNew)
    #expect(draft.hasChanges, "Abbrechen fragt weiter nach")

    await model.save(draft)
    #expect(model.draft == nil)
    let stored = try diary.store.list()
    #expect(
        Set(stored.map(\.summary))
            == (deleted ? ["meine Fassung"] : ["meine Fassung", "andere Fassung"]))
    let mine = try #require(stored.first { $0.summary == "meine Fassung" })
    #expect(mine.createdAt == original.createdAt && mine.source == .manual)
}

@MainActor @Test func getipptesWaehrendDesSichernsBleibtImFormular() async throws {
    let diary = try await TestDiary()
    diary.model.newEntry()
    let draft = try #require(diary.model.draft)
    draft.summary = "eins"
    async let saving: Void = diary.model.save(draft)
    try await eventually { draft.isSaving || diary.model.draft == nil }
    if draft.isSaving { draft.summary = "eins zwei" }
    await saving
    if let open = diary.model.draft { await diary.model.save(open) }
    #expect(diary.model.draft == nil)
    #expect(try diary.store.list().map(\.summary) == [draft.summary])
}

@MainActor @Test func loeschenEntferntNurDieGezeigteFassung() async throws {
    let items = (0..<3).map { entry(date(24, 10 + $0), summary: "Eintrag \($0)") }
    let diary = try await TestDiary(items)
    let model = diary.model
    await model.delete(items[1])
    #expect(model.currentDay?.entries == [items[0], items[2]])
    #expect(model.focusRequest == items[2].id)
    await model.delete(items[2])
    #expect(model.focusRequest == items[0].id)

    var other = items[0]
    other.summary = "inzwischen anders"
    other = try diary.store.update(other)
    await model.delete(items[0])
    #expect(try #require(model.deletionFailure).contains("inzwischen"))
    #expect(model.currentDay?.entries == [other])

    model.deletionFailure = nil
    try diary.store.delete(other.id)
    await model.delete(other)
    #expect(model.deletionFailure == nil, "Schon gelöscht ist kein Fehler")
    #expect(model.diary.days.isEmpty)
}

@MainActor @Test func offenerEntwurfWirdNichtErsetzt() async throws {
    let diary = try await TestDiary([entry()])
    let model = diary.model
    model.newEntry()
    let draft = try #require(model.draft)
    draft.summary = "Darf nicht verloren gehen"

    model.newEntry()
    #expect(model.draft === draft)
    model.edit(entry())
    #expect(model.draft === draft)
}

@MainActor @Test func abbrechenFragtNurBeiAenderungenNach() async throws {
    let diary = try await TestDiary([entry()])
    let model = diary.model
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

@MainActor @Test func neuerEintragBrauchtTextUndZeigtSeinenTag() async throws {
    let diary = try await TestDiary([entry(date(1, 9))])
    let model = diary.model
    model.filter.text = "demo"
    model.newEntry()
    let draft = try #require(model.draft)
    draft.project = "Lager"
    draft.summary = " \n"
    #expect(!draft.canSave)

    draft.summary = "Regal beschriftet"
    await model.save(draft)
    #expect(!model.filter.isActive)
    #expect(model.currentDay?.entries.map(\.summary) == ["Regal beschriftet"])
    #expect(model.currentDay?.entries.first?.source == .manual)
}

@MainActor @Test func eintragGehoertZumTagDesBeginns() async throws {
    let draft = EntryDraft(entry(date(24, 23, 58), source: .manual, summary: ""), isNew: true)
    draft.summary = "Kurz vor Mitternacht begonnen"
    let diary = try await TestDiary()
    await diary.model.save(draft, now: date(25, 0, 5))
    let stored = try #require(try diary.store.list().first)
    #expect(stored.createdAt == date(24, 23, 58))
    #expect(stored.updatedAt == date(25, 0, 5))
}

@MainActor @Test func tagesseiteNenntDasJahr() async throws {
    let diary = try await TestDiary()
    let model = diary.model
    func subtitle(_ openItems: String) -> String {
        DayPage(
            model: model,
            day: DiaryDay(date: date(24, 0), entries: [entry(openItems: openItems)])
        ).subtitle
    }
    #expect(subtitle("") == "2026 · 1 Eintrag")
    #expect(subtitle("a\nb") == "2026 · 1 Eintrag, 2 Punkte offen")
}
