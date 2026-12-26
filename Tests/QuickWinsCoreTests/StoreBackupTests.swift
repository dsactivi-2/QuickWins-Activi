import Foundation
import GRDB
import Testing

@testable import QuickWinsCore

/// Eigener Ordner je Test, wird am Ende gelöscht.
private final class Folder {
    let url = FileManager.default.temporaryDirectory.appending(path: "quickwins-\(UUID())")
    var diary: URL { url.appending(path: "tagebuch.sqlite") }
    var backup: URL { url.appending(path: "sicherung.sqlite") }

    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Tagebuch mit allen Arten von Einträgen: Automatik, von Hand, geändert und gelöscht.
    func filledStore() throws -> Store {
        let store = try Store(url: diary)
        try store.upsert(entry("Automatik 🎉", session: "a"))
        try store.upsert(entry("von Hand", source: .manual))
        var edited = try store.upsert(entry("alt", session: "b"))
        edited.summary = "geändert"
        edited.openItems = "Rest"
        try store.update(edited)
        try store.delete(store.upsert(entry("weg", session: "c")).id)
        return store
    }

    func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

private func entry(
    _ summary: String, session: String? = nil, source: Source = .codex,
    at date: Date = Date(timeIntervalSinceReferenceDate: 800_000_000.123_456_7)
) -> Entry {
    Entry(createdAt: date, source: source, sessionID: session, project: "demo", summary: summary)
}

private func permissions(_ url: URL) throws -> Int? {
    try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
}

@Test func sichernUndWiederherstellenErhaeltAlleFelder() throws {
    let folder = try Folder()
    let store = try folder.filledStore()
    let expected = try store.changes(since: 0)
    #expect(expected.contains { $0.entry.deletedAt != nil && $0.entry.isEditedByHand })
    try store.backup(to: folder.backup)
    #expect(try permissions(folder.backup) == 0o600)

    // Ziel fehlt samt Ordner, wie auf einem anderen Rechner.
    let other = folder.url.appending(path: "neu/tagebuch.sqlite")
    #expect(try Store.restore(from: folder.backup, to: other) == nil)
    #expect(try Store(url: other).changes(since: 0) == expected)
    #expect(try permissions(other) == 0o600)
}

@Test func leeresZielBrauchtKeineSicherung() throws {
    let folder = try Folder()
    let expected = try folder.filledStore().changes(since: 0)
    try Store(url: folder.diary).backup(to: folder.backup)
    let target = folder.url.appending(path: "leer.sqlite")
    try Data().write(to: target)
    #expect(try Store.restore(from: folder.backup, to: target) == nil)
    #expect(try Store(url: target).changes(since: 0) == expected)
}

@Test func sicherungWaehrendAnderesProgrammSchreibt() async throws {
    let folder = try Folder()
    let store = try Store(url: folder.diary)
    try store.upsert(entry("Anfang"))
    let diary = folder.diary
    let writer = Task.detached {
        let other = try Store(url: diary)
        var count = 0
        while !Task.isCancelled {
            // Beide Änderungen gehören zusammen, eine halbe Transaktion fiele auf.
            let sql = """
                UPDATE entry SET project = '\(count)' WHERE number = 1;
                UPDATE entry SET summary = '\(count)' WHERE number = 1;
                """
            try await other.database.write { try $0.execute(sql: sql) }
            try other.upsert(entry(String(repeating: "Text ", count: 500)))
            count += 1
        }
        return count
    }
    var sizes: [Int] = []
    for number in 0..<10 {
        let file = folder.url.appending(path: "sicherung-\(number).sqlite")
        try store.backup(to: file)
        let changes = try Store(url: file).changes(since: 0)
        // Lückenlose Nummern: Es fehlt kein Eintrag aus der Mitte.
        #expect(changes.map(\.number) == (1...Int64(changes.count)).map { $0 })
        let first = try #require(changes.first?.entry)
        #expect(first.summary == "Anfang" || first.project == first.summary)
        sizes.append(changes.count)
        try await Task.sleep(for: .milliseconds(20))
    }
    writer.cancel()
    #expect(try await writer.value > 0)
    #expect(sizes == sizes.sorted())
    #expect(sizes.last! > 1)
}

@Test func wiederherstellenSichertVorherUndErreichtOffeneProgramme() throws {
    let folder = try Folder()
    let open = try folder.filledStore()
    let backedUp = try open.changes(since: 0)
    try open.backup(to: folder.backup)
    try open.upsert(entry("nach der Sicherung"))
    let latest = try open.changes(since: 0)

    let previous = try #require(try Store.restore(from: folder.backup, to: folder.diary))
    #expect(try permissions(previous) == 0o600)
    #expect(try Store(url: previous).changes(since: 0) == latest)
    #expect(try open.changes(since: 0) == backedUp)
    // Was ein offenes Programm danach schreibt, landet im wiederhergestellten Tagebuch.
    try open.upsert(entry("später"))
    #expect(try Store(url: folder.diary).changes(since: 0).count == backedUp.count + 1)
    #expect(
        try folder.names()
            == ["sicherung.sqlite", previous.lastPathComponent, "tagebuch.sqlite"])
}

@Test func symlinkZumTagebuchBleibtErhalten() throws {
    let folder = try Folder()
    let store = try folder.filledStore()
    let expected = try store.changes(since: 0)
    try store.backup(to: folder.backup)
    let link = folder.url.appending(path: "link.sqlite")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.diary)
    for damaged in [false, true] {
        if damaged { try Data("kaputt".utf8).write(to: folder.diary) }
        #expect(try Store.restore(from: folder.backup, to: link) != nil)
        #expect(try Store(url: folder.diary).changes(since: 0) == expected)
        #expect(
            try FileManager.default.destinationOfSymbolicLink(atPath: link.path)
                == folder.diary.path)
    }
}

/// Veränderte Sicherungen und wie die Meldung beginnt.
private let badBackups: [(@Sendable (URL) throws -> Void, String)] = [
    ({ try Data().write(to: $0) }, "ist leer"),
    ({ try Data("kein Tagebuch".utf8).write(to: $0) }, "ist beschädigt"),
    ({ try Data(contentsOf: $0).dropLast(5_000).write(to: $0) }, "ist beschädigt"),
    // Kopf und erste Seite stimmen, nur der Inhalt ist kaputt.
    (
        {
            var data = try Data(contentsOf: $0)
            data.replaceSubrange(4_096..<4_196, with: Data(repeating: 0xFF, count: 100))
            try data.write(to: $0)
        }, "ist beschädigt"
    ),
    // SQLite findet hier keinen Fehler, QuickWins kann die Quelle aber nicht lesen.
    ({ try execute("UPDATE entry SET source = 'unbekannt'", $0) }, "ist beschädigt"),
    ({ try execute("PRAGMA user_version = 2", $0) }, "neueren Version"),
    ({ try execute("PRAGMA application_id = 1", $0) }, "andere SQLite-Datei"),
    ({ try FileManager.default.removeItem(at: $0) }, "gibt es nicht"),
]

private func execute(_ sql: String, _ url: URL) throws {
    try DatabaseQueue(path: url.path).writeWithoutTransaction { try $0.execute(sql: sql) }
}

@Test(arguments: badBackups.indices)
func unbrauchbareSicherungLaesstDasTagebuchUnveraendert(index: Int) throws {
    let folder = try Folder()
    let store = try folder.filledStore()
    try store.backup(to: folder.backup)
    let (change, message) = badBackups[index]
    try change(folder.backup)
    let before = try Data(contentsOf: folder.diary)
    let names = try folder.names()

    let error = #expect(throws: StoreError.self) {
        try Store.restore(from: folder.backup, to: folder.diary)
    }
    #expect(error?.localizedDescription.contains(message) == true, "\(String(describing: error))")
    #expect(try Data(contentsOf: folder.diary) == before)
    #expect(try folder.names() == names)
}

@Test(arguments: ["selbst", "Symlink", "Hardlink"])
func tagebuchIstNichtSeineEigeneSicherung(kind: String) throws {
    let folder = try Folder()
    _ = try folder.filledStore()
    let before = try Data(contentsOf: folder.diary)
    var source = folder.backup
    switch kind {
    case "Symlink":
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: folder.diary)
    case "Hardlink": try FileManager.default.linkItem(at: folder.diary, to: source)
    default: source = folder.diary
    }
    #expect(throws: StoreError.sameFile(source.path)) {
        try Store.restore(from: source, to: folder.diary)
    }
    #expect(try Data(contentsOf: folder.diary) == before)
}

@Test func beschaedigtesTagebuchWirdSamtNebendateienGesichert() throws {
    let folder = try Folder()
    let expected = try folder.filledStore().changes(since: 0)
    try Store(url: folder.diary).backup(to: folder.backup)
    let damaged = Data("beschädigtes Tagebuch".utf8)
    let journal = Data("Rest eines Journals".utf8)
    try damaged.write(to: folder.diary)
    try journal.write(to: URL(filePath: folder.diary.path + "-wal"))

    let previous = try #require(try Store.restore(from: folder.backup, to: folder.diary))
    #expect(try Data(contentsOf: previous) == damaged)
    #expect(try Data(contentsOf: URL(filePath: previous.path + "-wal")) == journal)
    #expect(try permissions(previous) == 0o600)
    #expect(try Store(url: folder.diary).changes(since: 0) == expected)
    #expect(try permissions(folder.diary) == 0o600)
    #expect(try folder.names().count == 4)
}

@Test func abgeschnittenesTagebuchWirdGesichertUndErsetzt() throws {
    let folder = try Folder()
    let expected = try folder.filledStore().changes(since: 0)
    try Store(url: folder.diary).backup(to: folder.backup)
    let damaged = try Data(contentsOf: folder.diary).dropLast(5_000)
    try damaged.write(to: folder.diary)

    let previous = try #require(try Store.restore(from: folder.backup, to: folder.diary))
    #expect(try Data(contentsOf: previous) == damaged)
    #expect(try Store(url: folder.diary).changes(since: 0) == expected)
}

@Test func beschaedigterInhaltWirdTrotzdemGesichertUndErsetzt() throws {
    let folder = try Folder()
    let expected = try folder.filledStore().changes(since: 0)
    try Store(url: folder.diary).backup(to: folder.backup)
    var data = try Data(contentsOf: folder.diary)
    data.replaceSubrange(4_096..<4_196, with: Data(repeating: 0xFF, count: 100))
    try data.write(to: folder.diary)

    let unusable = folder.url.appending(path: "unbrauchbar.sqlite")
    #expect(throws: StoreError.damaged(folder.diary.path)) {
        try Store(existing: folder.diary).backup(to: unusable)
    }
    #expect(!FileManager.default.fileExists(atPath: unusable.path))

    let previous = try #require(try Store.restore(from: folder.backup, to: folder.diary))
    #expect(try Data(contentsOf: previous).dropFirst(4_096) == data.dropFirst(4_096))
    #expect(try Store(url: folder.diary).changes(since: 0) == expected)
}

@Test func abbruchBeimErsetzenLaesstDasTagebuchUnveraendert() throws {
    let folder = try Folder()
    let store = try folder.filledStore()
    try store.backup(to: folder.backup)
    try store.upsert(entry("nur im Tagebuch"))
    let before = try Data(contentsOf: folder.diary)

    // Ohne Journal kann SQLite nicht schreiben, der Fehler kommt erst beim Ersetzen.
    let journal = folder.diary.path + "-journal"
    try FileManager.default.createDirectory(atPath: journal, withIntermediateDirectories: false)
    #expect(throws: StoreError.self) {
        try Store.restore(from: folder.backup, to: folder.diary)
    }
    #expect(try Data(contentsOf: folder.diary) == before)

    // Dasselbe beim beschädigten Tagebuch: Schon die Kopie der Nebendatei scheitert.
    let damaged = Data("kaputt".utf8)
    try damaged.write(to: folder.diary)
    #expect(throws: (any Error).self) {
        try Store.restore(from: folder.backup, to: folder.diary)
    }
    #expect(try Data(contentsOf: folder.diary) == damaged)
}

@Test func fremdeDateiAmZielWirdNichtErsetzt() throws {
    let folder = try Folder()
    try folder.filledStore().backup(to: folder.backup)
    let foreign = folder.url.appending(path: "fremd.sqlite")
    try execute("CREATE TABLE notizen (text TEXT)", foreign)
    let before = try Data(contentsOf: foreign)
    #expect(throws: StoreError.foreignDatabase(foreign.path)) {
        try Store.restore(from: folder.backup, to: foreign)
    }
    #expect(try Data(contentsOf: foreign) == before)
}

@Test func sicherungUndExportUeberschreibenNichts() throws {
    let folder = try Folder()
    let store = try folder.filledStore()
    let existing = folder.url.appending(path: "wichtig.json")
    try Data("wichtig".utf8).write(to: existing)
    let link = folder.url.appending(path: "link.json")
    let target = folder.url.appending(path: "ziel.json")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

    for file in [existing, link] {
        #expect(throws: StoreError.fileExists(file.path)) { try store.backup(to: file) }
        #expect(throws: StoreError.fileExists(file.path)) {
            try ExportFormat.json.export(store, to: file)
        }
    }
    #expect(try Data(contentsOf: existing) == Data("wichtig".utf8))
    #expect(!FileManager.default.fileExists(atPath: target.path))
}

@Test func fehlendesTagebuchWirdNichtAngelegt() throws {
    let folder = try Folder()
    #expect(throws: StoreError.noDiary(folder.diary.path)) { try Store(existing: folder.diary) }
    #expect(try folder.names().isEmpty)
}

@Test func jsonExportHatFesteFeldnamen() throws {
    let folder = try Folder()
    let store = try Store(url: folder.diary)
    let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
    let date = Date(timeIntervalSince1970: 1_000.25)
    try store.upsert(
        Entry(
            id: id, createdAt: date, source: .claudeCode, sessionID: "s", project: "a/b",
            summary: "Größe", openItems: "Rest"))
    try store.delete(store.upsert(entry("gelöscht")).id)
    let file = folder.url.appending(path: "export.json")
    try ExportFormat.json.export(store, to: file)

    #expect(try permissions(file) == 0o600)
    #expect(
        try String(contentsOf: file, encoding: .utf8) == """
            [
              {
                "createdAt" : "1970-01-01T00:16:40.250Z",
                "id" : "00000000-0000-0000-0000-000000000001",
                "isEditedByHand" : false,
                "openItems" : "Rest",
                "project" : "a/b",
                "sessionID" : "s",
                "source" : "claude-code",
                "summary" : "Größe",
                "updatedAt" : "1970-01-01T00:16:40.250Z"
              }
            ]
            """)
}

@Test func markdownExportOrdnetNachTagen() throws {
    var first = entry("Tests ergänzt", at: Date(timeIntervalSince1970: 90_000))
    first.openItems = "Doku"
    let entries = [
        first, entry("früher", at: Date(timeIntervalSince1970: 86_400)),
        entry("gestern", source: .manual, at: Date(timeIntervalSince1970: 0)),
    ]
    let text = ExportFormat.markdown.markdown(entries, timeZone: .gmt)
    #expect(
        text == """
            # Tagebuch

            ## 1970-01-02

            ### 01:00 demo (codex)

            Tests ergänzt

            **Offen:**

            Doku

            ### 00:00 demo (codex)

            früher

            ## 1970-01-01

            ### 00:00 demo (manual)

            gestern

            """)
}
