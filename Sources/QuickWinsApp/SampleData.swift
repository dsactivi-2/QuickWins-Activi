import Foundation
import QuickWinsCore

extension DiaryModel {
    /// Wechselt die Beispieldaten. Gelesen und gesichert wird danach am selben Ort.
    func show(_ sample: DiaryModel) {
        searchText = ""
        load = sample.load
        store = sample.store
        reload()
    }
}

/// Beispieldaten, bis die App an den Speicher angebunden ist.
@MainActor
enum SampleData {
    struct UnreadableFile: LocalizedError {
        var errorDescription: String? {
            "Die Datei ist beschädigt oder gerade nicht erreichbar. An ihr wurde nichts geändert."
        }
    }

    static func model(_ entries: [Entry]) -> DiaryModel {
        var stored = entries
        return DiaryModel(
            load: { stored },
            store: { entry in
                stored.removeAll { $0.id == entry.id }
                stored.append(entry)
            }
        )
    }

    static func unreadable() -> DiaryModel {
        DiaryModel(load: { throw UnreadableFile() }, store: { _ in throw UnreadableFile() })
    }

    static func entries(now: Date = Date(), calendar: Calendar = .current) -> [Entry] {
        func at(_ daysAgo: Int, _ hour: Int, _ minute: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: now) ?? now
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }
        return [
            Entry(
                createdAt: at(0, 9, 12), source: .claudeCode, sessionID: "beispiel-1",
                project: "vereinsheft",
                summary: """
                    Import der Mitgliederliste repariert. Umlaute in Namen bleiben jetzt erhalten, \
                    doppelte Zeilen werden gemeldet statt still übersprungen.
                    """,
                openItems:
                    "Alte Exporte aus 2024 noch einmal einlesen\nHinweis im Handbuch ergänzen"),
            Entry(
                createdAt: at(0, 11, 40), source: .codex, sessionID: "beispiel-2",
                project: "wetterstation",
                summary:
                    "Messwerte werden alle fünf Minuten gesichert. Tests für Stromausfall ergänzt."
            ),
            Entry(
                createdAt: at(0, 15, 5), source: .manual, project: "",
                summary: "Mit Jana den Ablauf für die Übergabe am Montag besprochen."),
            Entry(
                createdAt: at(1, 10, 20), source: .hermes, sessionID: "beispiel-3",
                project: "haushaltsbuch",
                summary:
                    "Monatsübersicht nach Kategorien gebaut und mit den Belegen vom November geprüft.",
                openItems: "Runden bei Fremdwährungen klären", isEditedByHand: true),
            Entry(
                createdAt: at(1, 17, 48), source: .pi, sessionID: "beispiel-4",
                project: "wetterstation",
                summary: "Gehäuse vermessen und Halterung für den Regensensor angepasst."),
            Entry(
                createdAt: at(6, 14, 30), source: .chatGPT, sessionID: "beispiel-5",
                project: "vereinsheft",
                summary:
                    "Drei Varianten für die Einladung zum Sommerfest verglichen, die kurze gewählt."
            ),
            Entry(
                createdAt: at(34, 8, 55), source: .claudeAI, sessionID: "beispiel-6",
                project: "werkstatt-und-lager-inventarverwaltung-mit-sehr-langem-projektnamen",
                summary: """
                    Bestandsliste vollständig überarbeitet. Jedes Regal hat jetzt eine eigene Kennung, \
                    die auf dem Etikett, in der Liste und in der Suche gleich geschrieben wird. Beim \
                    Einlesen werden fehlende Angaben markiert, die Zeile bleibt aber erhalten. Die \
                    Auswertung zeigt je Regal, was nachbestellt werden muss, und fasst gleiche Artikel \
                    aus verschiedenen Lieferungen zusammen.

                    Danach alle 412 Einträge gegen die Papierliste geprüft und elf Abweichungen \
                    berichtigt.
                    """,
                openItems: """
                    - Lieferanten ohne Telefonnummer nachtragen, sobald die Rückmeldung aus dem Einkauf \
                    da ist
                    - Etiketten für Regal 7 neu drucken
                    """),
        ]
    }
}
