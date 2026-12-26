import Foundation
import Observation
import QuickWinsCore

/// Alles, was die Ansichten zeigen. Woher Einträge kommen und wohin sie gehen, bestimmen `load`
/// und `store`.
@MainActor @Observable
final class DiaryModel {
    @ObservationIgnored var load: () throws -> [Entry]
    @ObservationIgnored var store: (Entry) throws -> Void

    private(set) var days: [DiaryDay] = []
    private(set) var failure: String?
    var selectedDay: Date?
    var searchText = ""
    var draft: EntryDraft?

    init(load: @escaping () throws -> [Entry], store: @escaping (Entry) throws -> Void) {
        self.load = load
        self.store = store
        reload()
    }

    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var results: [DiaryDay] {
        days.compactMap { day in
            let hits = day.entries.filter { $0.matches(searchText) }
            return hits.isEmpty ? nil : DiaryDay(date: day.date, entries: hits)
        }
    }

    var currentDay: DiaryDay? { days.first { $0.date == selectedDay } }

    func reload() {
        do {
            days = DiaryDay.group(try load())
            failure = nil
            if currentDay == nil { selectedDay = days.first?.date }
        } catch {
            days = []
            failure = error.localizedDescription
        }
    }

    /// Ein unlesbares Tagebuch nimmt auch keinen neuen Eintrag an.
    func newEntry() {
        guard failure == nil, draft == nil else { return }
        draft = EntryDraft(Entry(source: .manual, project: "", summary: ""), isNew: true)
    }

    func edit(_ entry: Entry) {
        guard draft == nil else { return }
        draft = EntryDraft(entry, isNew: false)
    }

    func cancelDraft() {
        guard let draft else { return }
        if draft.hasChanges { draft.asksToDiscard = true } else { self.draft = nil }
    }

    /// Schließt den Entwurf erst, wenn der Eintrag wirklich gespeichert ist.
    func save(_ draft: EntryDraft, now: Date = Date()) {
        guard draft.canSave else { return }
        guard draft.hasChanges else {
            self.draft = nil
            return
        }
        let entry = draft.entry(savedAt: now)
        do {
            try store(entry)
        } catch {
            draft.failure = error.localizedDescription
            return
        }
        self.draft = nil
        reload()
        if draft.isNew {
            searchText = ""
            selectedDay = days.first { $0.entries.contains { $0.id == entry.id } }?.date
        }
    }
}

struct DiaryDay: Equatable, Identifiable {
    var date: Date
    var entries: [Entry]
    var id: Date { date }

    var openCount: Int { entries.reduce(0) { $0 + $1.openLines.count } }

    /// „3 Einträge“ und, falls vorhanden, „2 offen“.
    var counts: [String] {
        [counted(entries.count, "Eintrag", "Einträge")]
            + (openCount > 0 ? ["\(openCount) offen"] : [])
    }

    /// Neuester Tag zuerst, innerhalb eines Tages in der Reihenfolge des Geschehens.
    static func group(_ entries: [Entry], calendar: Calendar = .current) -> [DiaryDay] {
        Dictionary(grouping: entries.filter { $0.deletedAt == nil }) {
            calendar.startOfDay(for: $0.createdAt)
        }
        .map { DiaryDay(date: $0, entries: $1.sorted { $0.createdAt < $1.createdAt }) }
        .sorted { $0.date > $1.date }
    }
}

/// Ein Eintrag, während er im Formular steht.
@MainActor @Observable
final class EntryDraft: Identifiable {
    let original: Entry
    let isNew: Bool
    var project: String
    var summary: String
    var openItems: String
    var failure: String?
    var asksToDiscard = false

    init(_ entry: Entry, isNew: Bool) {
        original = entry
        self.isNew = isNew
        project = entry.project
        summary = entry.summary
        openItems = entry.openItems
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
