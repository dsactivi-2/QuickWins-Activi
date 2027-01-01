import Foundation
import Observation
import QuickWinsCore

/// Alles, was die Ansichten zeigen. Gelesen, gesucht und geschrieben wird abseits des Main Threads.
@MainActor @Observable
final class DiaryModel {
    /// So viele Einträge zeigt eine Seite, danach kommt „Weitere anzeigen“.
    static let pageSize = 50

    @ObservationIgnored private let file: DiaryFile
    @ObservationIgnored private var search: Task<Void, Never>?

    private(set) var diary = Diary()
    private(set) var failure: String?
    var selectedDay: Date? {
        didSet { if selectedDay != oldValue { shownCount = Self.pageSize } }
    }
    var filter = EntryFilter() {
        didSet { if filter != oldValue { find(afterTyping: filter.text != oldValue.text) } }
    }
    /// Treffer zum zuletzt fertig gesuchten Filter. Solange die Suche läuft, bleiben die alten stehen.
    private(set) var hits: Hits?
    private(set) var shownCount = pageSize
    var draft: EntryDraft?
    /// Eintrag, dessen Löschen noch bestätigt werden muss.
    var deletion: Entry?
    var deletionFailure: String?
    /// Eintrag, zu dem der Fokus springen soll, weil der bisherige Ort gleich verschwindet.
    var focusRequest: Entry.ID?

    init(file: DiaryFile) {
        self.file = file
    }

    var isReading: Bool { diary.version == 0 && failure == nil }
    var currentDay: DiaryDay? { diary.days.first { $0.date == selectedDay } }

    /// Übernimmt laufend, was andere Programme schreiben. Nach einem Fehler geht es erst mit
    /// „Erneut versuchen“ weiter.
    func follow() async {
        while !Task.isCancelled {
            if failure == nil { await refresh() }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Was die Seite gerade zeigt: Treffer oder der gewählte Tag, bis zur Obergrenze.
    var shown: [DiaryDay] {
        (hits?.days ?? currentDay.map { [$0] } ?? []).limited(to: shownCount)
    }

    func refresh() async {
        do {
            let latest = try await file.read(since: diary.version)
            failure = nil
            // Zwei Läufe können sich überholen, der ältere Stand zählt dann nicht mehr.
            if let latest, latest.version > diary.version { show(latest) }
        } catch {
            diary = Diary()
            hits = nil
            failure = readable(error)
        }
    }

    private func show(_ latest: Diary) {
        let last = currentDay?.entries.prefix(shownCount).last?.id
        diary = latest
        if filter.isActive {
            find(afterTyping: false)
        } else if let day = currentDay {
            keepShown(last, in: day.entries)
        }
        if currentDay == nil { selectedDay = diary.days.first?.date }
    }

    /// Neue Einträge davor schieben den letzten gezeigten nicht von der Seite, er könnte den Fokus
    /// haben.
    private func keepShown(_ last: Entry.ID?, in entries: [Entry]) {
        guard let last, let index = entries.firstIndex(where: { $0.id == last }) else { return }
        shownCount = max(shownCount, index + 1)
    }

    private func find(afterTyping: Bool) {
        search?.cancel()
        guard filter.isActive else {
            hits = nil
            shownCount = Self.pageSize
            return
        }
        let (filter, days) = (filter, diary.days)
        search = Task {
            if afterTyping { try? await Task.sleep(for: .milliseconds(200)) }
            guard let found = await Hits.find(filter, in: days), !Task.isCancelled else { return }
            let last = hits?.entries.prefix(shownCount).last?.id
            if hits?.filter == filter {
                keepShown(last, in: found.entries)
            } else {
                shownCount = Self.pageSize
            }
            hits = found
        }
    }

    func open(_ day: Date) {
        filter = EntryFilter()
        selectedDay = day
    }

    func showMore() {
        let count = shownCount
        shownCount += Self.pageSize
        focusRequest = shown.flatMap(\.entries).dropFirst(count).first?.id
    }

    /// Ein unlesbares Tagebuch nimmt auch keinen neuen Eintrag an.
    func newEntry() {
        guard failure == nil, !isReading, draft == nil else { return }
        draft = EntryDraft(Entry(source: .manual, project: "", summary: ""), isNew: true)
    }

    func edit(_ entry: Entry) {
        guard draft == nil else { return }
        draft = EntryDraft(entry, isNew: false)
    }

    func cancelDraft() {
        guard let draft, !draft.isSaving else { return }
        if draft.hasChanges { draft.asksToDiscard = true } else { self.draft = nil }
    }

    /// Schließt den Entwurf erst, wenn der Eintrag wirklich gespeichert ist.
    func save(_ draft: EntryDraft, now: Date = Date()) async {
        guard draft.canSave, !draft.isSaving else { return }
        guard draft.hasChanges else {
            self.draft = nil
            return
        }
        let entry = draft.entry(savedAt: now)
        let wasNew = draft.isNew
        draft.isSaving = true
        draft.failure = nil
        defer { draft.isSaving = false }
        let redacted = await Self.redacted(entry)
        if redacted.texts != entry.texts, draft.noticed != entry.texts {
            draft.noticed = entry.texts
            draft.failure = Self.notice(for: entry, savedAs: redacted)
            return
        }
        do {
            let saved = try await file.save(entry, replacing: wasNew ? nil : draft.original)
            // Was während des Sicherns getippt wurde, bleibt im Formular stehen.
            if draft.entry(savedAt: now) == entry { self.draft = nil } else { draft.stored(saved) }
        } catch let error as StoreError {
            switch error {
            case .changedMeanwhile: draft.detach("geändert. Die andere Fassung steht im Tagebuch.")
            case .notFound: draft.detach("gelöscht.")
            default: draft.failure = readable(error)
            }
            return await refresh()
        } catch {
            draft.failure = readable(error)
            return
        }
        await refresh()
        guard wasNew,
            let day = diary.days.first(where: { $0.entries.contains { $0.id == entry.id } })
        else { return }
        open(day.date)
        keepShown(entry.id, in: day.entries)
    }

    @concurrent private static func redacted(_ entry: Entry) async -> Entry { entry.redacted }

    /// Zeigt nur die gefilterte Fassung, nie den erkannten Wert.
    private static func notice(for entry: Entry, savedAs redacted: Entry) -> String {
        let changes = zip(["Projekt", "Erledigt", "Noch offen"], zip(entry.texts, redacted.texts))
            .filter { $1.0 != $1.1 }
            .map { "\($0): „\($1.1)“" }
        return "Etwas im Text sieht wie Zugangsdaten aus. Formuliere es um oder drücke noch einmal "
            + "„Sichern“, dann wird es so gespeichert:\n" + changes.joined(separator: "\n")
    }

    /// Löscht nur die Fassung, die beim Nachfragen zu sehen war.
    func delete(_ entry: Entry) async {
        let entries = shown.flatMap(\.entries)
        do {
            try await file.delete(entry)
        } catch StoreError.notFound {
            // Ein anderes Programm war schneller, das Ziel ist erreicht.
        } catch StoreError.changedMeanwhile {
            deletionFailure =
                "Der Eintrag wurde inzwischen von einem anderen Programm geändert. Lies die neue "
                + "Fassung und lösche sie dann, wenn du willst."
            return await refresh()
        } catch {
            deletionFailure = readable(error)
            return await refresh()
        }
        await refresh()
        // Erst wenn der Eintrag von der Seite ist, stimmt der Ort seines Nachbarn.
        await search?.value
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        focusRequest = (entries.dropFirst(index + 1).first ?? entries.prefix(index).last)?.id
    }
}

/// Stand des ganzen Tagebuchs, fertig für die Anzeige.
struct Diary: Sendable {
    /// Steigt mit jedem neuen Stand. 0: noch nicht gelesen.
    var version = 0
    var days: [DiaryDay] = []
    var months: [DiaryMonth] = []
    var projects: [String] = []
    var sources: [Source] = []

    init() {}

    init(version: Int, entries: some Collection<Entry>) {
        self.version = version
        days = DiaryDay.group(entries)
        for day in days {
            let title = day.date.monthTitle
            if months.last?.title == title {
                months[months.count - 1].days.append(day)
            } else {
                months.append(DiaryMonth(title: title, days: [day]))
            }
        }
        projects = Set(entries.map(\.projectTitle)).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        let used = Set(entries.map(\.source))
        sources = Source.allCases.filter(used.contains)
    }
}

struct DiaryMonth: Identifiable, Sendable {
    var title: String
    var days: [DiaryDay]
    var id: String { title }
}

struct DiaryDay: Equatable, Identifiable, Sendable {
    let date: Date
    let entries: [Entry]
    let openCount: Int
    var id: Date { date }

    init(date: Date, entries: [Entry]) {
        self.date = date
        self.entries = entries
        openCount = entries.reduce(0) { $0 + $1.openLines.count }
    }

    /// „3 Einträge“ und, falls vorhanden, „2 offen“.
    var counts: [String] {
        [counted(entries.count, "Eintrag", "Einträge")]
            + (openCount > 0 ? ["\(openCount) offen"] : [])
    }

    /// Neuester Tag zuerst, innerhalb eines Tages in der Reihenfolge des Geschehens.
    static func group(_ entries: some Collection<Entry>, calendar: Calendar = .current)
        -> [DiaryDay]
    {
        Dictionary(grouping: entries.filter { $0.deletedAt == nil }) {
            calendar.startOfDay(for: $0.createdAt)
        }
        .map { date, entries in
            DiaryDay(
                date: date,
                // Ohne die Kennung tauschten gleichzeitige Einträge bei jedem Lesen die Plätze.
                entries: entries.sorted {
                    ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString)
                })
        }
        .sorted { $0.date > $1.date }
    }
}

/// Suchwörter, Projekt und Quelle. Alle drei müssen passen.
struct EntryFilter: Equatable, Sendable {
    var text = ""
    var project: String?
    var source: Source?

    var isActive: Bool { !text.trimmed.isEmpty || project != nil || source != nil }

    /// „Suche nach „Regal“, Projekt Lager, Quelle Codex“
    var title: String {
        [
            text.trimmed.isEmpty ? nil : "Suche nach „\(text.trimmed)“",
            project.map { "Projekt \($0)" }, source.map { "Quelle \($0.title)" },
        ].compactMap(\.self).joined(separator: ", ")
    }

    func matches(_ entry: Entry) -> Bool {
        (project == nil || project == entry.projectTitle)
            && (source == nil || source == entry.source) && entry.matches(text)
    }
}

/// Treffer einer Suche, neuester Tag zuerst.
struct Hits: Sendable {
    var filter: EntryFilter
    var entries: [Entry]
    var days: [DiaryDay]

    /// - Returns: `nil`, wenn die Suche unterwegs abgebrochen wurde
    @concurrent static func find(_ filter: EntryFilter, in days: [DiaryDay]) async -> Hits? {
        var hits = Hits(filter: filter, entries: [], days: [])
        for day in days {
            if Task.isCancelled { return nil }
            let entries = day.entries.filter(filter.matches)
            guard !entries.isEmpty else { continue }
            hits.entries += entries
            hits.days.append(DiaryDay(date: day.date, entries: entries))
        }
        return hits
    }
}

extension [DiaryDay] {
    /// Die ersten Einträge über alle Tage hinweg.
    func limited(to count: Int) -> [DiaryDay] {
        var rest = count
        var limited: [DiaryDay] = []
        for day in self where rest > 0 {
            limited.append(
                day.entries.count <= rest
                    ? day : DiaryDay(date: day.date, entries: [Entry](day.entries.prefix(rest)))
            )
            rest -= day.entries.count
        }
        return limited
    }
}

/// Ein Eintrag, während er im Formular steht.
@MainActor @Observable
final class EntryDraft: Identifiable {
    private(set) var original: Entry
    private(set) var isNew: Bool
    var project: String
    var summary: String
    var openItems: String
    var failure: String?
    var asksToDiscard = false
    var isSaving = false
    /// Texte, zu denen der Hinweis auf Zugangsdaten schon kam. Nur genau diese speichert das nächste
    /// „Sichern“ gefiltert.
    @ObservationIgnored var noticed: [String]?

    init(_ entry: Entry, isNew: Bool) {
        original = entry
        self.isNew = isNew
        project = entry.project
        summary = entry.summary
        openItems = entry.openItems
    }

    /// Ab jetzt eine Änderung an dem Eintrag, der gerade gespeichert wurde.
    func stored(_ entry: Entry) {
        original = entry
        isNew = false
    }

    /// Ein anderes Programm hat denselben Eintrag angefasst. Der Text im Formular wird zu einem
    /// eigenen neuen Eintrag desselben Tages, damit keine Fassung verloren geht.
    func detach(_ change: String) {
        original = Entry(createdAt: original.createdAt, source: .manual, project: "", summary: "")
        isNew = true
        failure =
            "Ein anderes Programm hat den Eintrag inzwischen \(change) „Sichern“ legt deinen Text "
            + "als neuen Eintrag an."
    }

    var canSave: Bool { !summary.trimmed.isEmpty }

    /// Vergleicht wie gespeichert wird. Leerzeichen am Rand allein sind keine Änderung.
    var hasChanges: Bool {
        project.trimmed != original.project.trimmed || summary.trimmed != original.summary.trimmed
            || openItems.trimmed != original.openItems.trimmed
    }

    func entry(savedAt now: Date) -> Entry {
        var entry = original
        entry.project = project.trimmed
        entry.summary = summary.trimmed
        entry.openItems = openItems.trimmed
        entry.updatedAt = now
        entry.isEditedByHand = true
        return entry
    }
}

extension Entry {
    /// Offene Punkte, einer je Zeile, ohne Aufzählungszeichen.
    var openLines: [String] {
        openItems.split(whereSeparator: \.isNewline)
            .map { line in
                let text = String(line).trimmed
                if text == "-" || text == "*" { return "" }
                return text.hasPrefix("- ") || text.hasPrefix("* ")
                    ? String(text.dropFirst(2)).trimmed : text
            }
            .filter { !$0.isEmpty }
    }

    var texts: [String] { [project, summary, openItems] }

    var redacted: Entry {
        var entry = self
        entry.project = redact(project)
        entry.summary = redact(summary)
        entry.openItems = redact(openItems)
        return entry
    }

    var projectTitle: String { project.trimmed.isEmpty ? "Ohne Projekt" : project }

    /// Alle Wörter müssen vorkommen, Groß- und Kleinschreibung und Akzente sind egal.
    func matches(_ query: String) -> Bool {
        let text = [projectTitle, summary, openItems, source.title].joined(separator: "\n")
        return query.split(whereSeparator: \.isWhitespace)
            .allSatisfy { text.localizedStandardContains($0) }
    }
}

extension Source {
    var title: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .hermes: "Hermes"
        case .pi: "Pi"
        case .chatGPT: "ChatGPT"
        case .claudeAI: "Claude"
        case .manual: "Von Hand"
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension Date {
    private static let german = Date.FormatStyle(locale: Locale(identifier: "de_DE"))

    /// „Donnerstag, 24. Dezember“
    var dayTitle: String { formatted(Self.german.weekday(.wide).day().month(.wide)) }
    /// „Donnerstag, 24. Dezember 2026“
    var fullTitle: String { formatted(Self.german.weekday(.wide).day().month(.wide).year()) }
    /// „Donnerstag, 24.“
    var shortTitle: String {
        "\(formatted(Self.german.weekday(.wide))), \(formatted(Self.german.day()))."
    }
    /// „Dezember 2026“
    var monthTitle: String { formatted(Self.german.month(.wide).year()) }
    var timeTitle: String {
        formatted(Self.german.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
}

/// „1 Eintrag“, „3 Einträge“
func counted(_ count: Int, _ singular: String, _ plural: String) -> String {
    "\(count) \(count == 1 ? singular : plural)"
}
