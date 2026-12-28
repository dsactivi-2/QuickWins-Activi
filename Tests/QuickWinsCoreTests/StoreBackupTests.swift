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
    let restored = try Store.restore(from: folder.backup, to: other)
    #expect(restored.previous == nil && restored.hasChecksum)
    #expect(try Store(url: other).changes(since: 0) == expected)
    #expect(try permissions(other) == 0o600)
}

@Test func leeresZielBrauchtKeineSicherung() throws {
    let folder = try Folder()
    let expected = try folder.filledStore().changes(since: 0)
    try Store(url: folder.diary).backup(to: folder.backup)
    let target = folder.url.appending(path: "leer.sqlite")
    try Data().write(to: target)
    #expect(try Store.restore(from: folder.backup, to: target).previous == nil)
    #expect(try Store(url: target).changes(since: 0) == expected)
}

@Test func sicherungWaehrendAnderesProgrammSchreibt() async throws {
    let folder = try Folder()
    let store = try Store(url: folder.diary)
    try store.upsert(entry("0"))
    let diary = folder.diary
    let writer = Task.detached { try await writePairsUntilCancelled(diary) }
    var sizes: Set<Int> = []
    // Bis der Schreiber zwischen den Sicherungen nachweislich weitergekommen ist.
    for _ in 0..<2_000 where sizes.count < 5 {
        let file = folder.url.appending(path: "sicherung-\(UUID()).sqlite")
        try store.backup(to: file)
        let changes = try Store(url: file).changes(since: 0)
        // Lückenlose Nummern: Es fehlt kein Eintrag aus der Mitte.
        #expect(changes.map(\.number) == (1...Int64(changes.count)).map { $0 })
        let first = try #require(changes.first?.entry)
        #expect(first.summary == first.openItems || first.summary == "0")
        sizes.insert(changes.count)
        try await Task.sleep(for: .milliseconds(5))
    }
    writer.cancel()
    try await writer.value
    #expect(sizes.count == 5)
}

private func writePairsUntilCancelled(_ diary: URL) async throws {
    let store = try Store(url: diary)
    var count = 0
    while !Task.isCancelled {
        count += 1
        try writePair(count, store)
        try store.upsert(entry(String(repeating: "Text ", count: 500)))
        // Gibt den Thread frei, bei wenigen Kernen käme der Test sonst nicht weiter.
        try? await Task.sleep(for: .milliseconds(1))
    }
}

/// Synchron: Das Ende der Aufgabe bräche `write` mit `await` mitten im Schreiben ab.
private func writePair(_ count: Int, _ store: Store) throws {
    try store.database.write { db in
        // Beide Änderungen gehören zusammen, eine halbe Transaktion fiele auf.
        try db.execute(sql: "UPDATE entry SET summary = ? WHERE number = 1", arguments: [count])
        try db.execute(sql: "UPDATE entry SET openItems = ? WHERE number = 1", arguments: [count])
    }
}

@Test func wiederherstellenSichertVorherUndErreichtOffeneProgramme() throws {
    let folder = try Folder()
    let open = try folder.filledStore()
    let backedUp = try open.changes(since: 0)
    try open.backup(to: folder.backup)
    try open.upsert(entry("nach der Sicherung"))
    let latest = try open.changes(since: 0)

    let previous = try #require(
        try Store.restore(from: folder.backup, to: folder.diary).previous)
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
        #expect(try Store.restore(from: folder.backup, to: link).previous != nil)
        #expect(try Store(url: folder.diary).changes(since: 0) == expected)
        #expect(
            try FileManager.default.destinationOfSymbolicLink(atPath: link.path)
                == folder.diary.path)
    }
}

/// Entfernt die Prüfsumme, wie bei einer von Hand kopierten Datei.
private func removeChecksum(_ url: URL) throws {
    try Data(contentsOf: url).dropLast(16).write(to: url)
}

/// Veränderte Sicherungen ohne Prüfsumme und ein Teil der erwarteten Meldung.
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
    // Alle Zeilen sind lesbar, nur ein Index stimmt nicht. Das findet nur integrity_check.
    ({ try flip($0, at: 12_292, 4) }, "ist beschädigt"),
    (
        {
            try execute(
                """
                CREATE TABLE neu AS SELECT * FROM entry; DROP TABLE entry;
                ALTER TABLE neu RENAME TO entry
                """, $0)
        }, "ist beschädigt"
    ),
    ({ try execute("ALTER TABLE entry ADD COLUMN mehr TEXT", $0) }, "ist beschädigt"),
    (
        {
            try execute(
                "CREATE TRIGGER t AFTER INSERT ON entry BEGIN DELETE FROM entry; END", $0)
        }, "ist beschädigt"
    ),
    ({ try writeHotJournal(nextTo: $0) }, "nicht abgeschlossen"),
    ({ try execute("PRAGMA user_version = 2", $0) }, "neueren Version"),
    ({ try execute("PRAGMA application_id = 1", $0) }, "andere SQLite-Datei"),
    ({ try FileManager.default.removeItem(at: $0) }, "gibt es nicht"),
]

private func flip(_ url: URL, at offset: Int, _ bits: UInt8) throws {
    var data = try Data(contentsOf: url)
    data[offset] ^= bits
    try data.write(to: url)
}

private func writeHotJournal(nextTo url: URL) throws {
    let journal = Data([0xD9, 0xD5, 0x05, 0xF9, 0x20, 0xA1, 0x63, 0xD7]) + Data(count: 504)
    try journal.write(to: URL(filePath: url.path + "-journal"))
}

private func execute(_ sql: String, _ url: URL) throws {
    try DatabaseQueue(path: url.path).writeWithoutTransaction { try $0.execute(sql: sql) }
}

@Test(arguments: badBackups.indices)
func unbrauchbareSicherungLaesstDasTagebuchUnveraendert(index: Int) throws {
    let folder = try Folder()
    let store = try folder.filledStore()
    try store.backup(to: folder.backup)
    let (change, message) = badBackups[index]
    try removeChecksum(folder.backup)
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

    let previous = try #require(
        try Store.restore(from: folder.backup, to: folder.diary).previous)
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

    let previous = try #require(
        try Store.restore(from: folder.backup, to: folder.diary).previous)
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

    let previous = try #require(
        try Store.restore(from: folder.backup, to: folder.diary).previous)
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

@Test func beschaedigteSicherungWirdImmerErkannt() throws {
    let folder = try Folder()
    let store = try folder.filledStore()
    for number in 0..<20 {
        try store.upsert(entry("\(number) " + String(repeating: "Text ", count: 400)))
    }
    try store.backup(to: folder.backup)
    let intact = try Data(contentsOf: folder.backup)
    let before = try Data(contentsOf: folder.diary)
    // Feste Folge statt Zufall, damit ein Fehlschlag wiederholbar ist.
    var damaged = (0..<300).map { number in
        var data = intact
        data[number < 100 ? number : number * 7_919 % intact.count] ^= 1 << UInt8(number % 8)
        return data
    }
    damaged += [1, 8, 15, 17, 100, 3_000, 4_095, 4_112, 40_000].map { intact.dropLast($0) }
    damaged += [intact + Data(count: 1), intact + Data(count: 4_096)]
    for (number, data) in damaged.enumerated() {
        try data.write(to: folder.backup)
        #expect(throws: StoreError.self, "Nummer \(number)") {
            try Store.restore(from: folder.backup, to: folder.diary)
        }
    }
    #expect(try Data(contentsOf: folder.diary) == before)
    #expect(try folder.names() == ["sicherung.sqlite", "tagebuch.sqlite"])
}

@Test func vonHandKopiertesTagebuchHatKeinePruefsumme() throws {
    let folder = try Folder()
    let expected = try folder.filledStore().changes(since: 0)
    try FileManager.default.copyItem(at: folder.diary, to: folder.backup)
    let other = folder.url.appending(path: "neu.sqlite")
    #expect(try !Store.restore(from: folder.backup, to: other).hasChecksum)
    #expect(try Store(url: other).changes(since: 0) == expected)
}

@Test func beschaedigterIndexVerhindertDieKopieNicht() throws {
    let folder = try Folder()
    let store = try folder.filledStore()
    try store.backup(to: folder.backup)
    var last = try #require(try store.list().first)
    last.summary = "nur im Tagebuch"
    try store.update(last)
    // Der Index meldet jetzt 0 Zeilen, die Tabelle hat aber noch alle.
    try flip(folder.diary, at: 12_292, 4)
    let damaged = try Data(contentsOf: folder.diary)
    #expect(damaged[12_292] == 0)
    let count = try DatabaseQueue(path: folder.diary.path).read {
        try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM entry")
    }
    #expect(count == 0)

    let previous = try #require(
        try Store.restore(from: folder.backup, to: folder.diary).previous)
    #expect(try Data(contentsOf: previous) == damaged)
}

/// Der Kopf nennt weniger Seiten, als da sind, oder das Tagebuch sieht leer aus.
@Test(arguments: ["Seitenzahl", "leer"])
func irrefuehrenderKopfVerhindertDieKopieNicht(kind: String) throws {
    let folder = try Folder()
    try folder.filledStore().backup(to: folder.backup)
    var data = try Data(contentsOf: folder.diary)
    if kind == "leer" {
        data.replaceSubrange(60..<72, with: Data(count: 12))
        data.replaceSubrange(103..<105, with: Data(count: 2))
    } else {
        data[31] = 2
    }
    try data.write(to: folder.diary)
    let previous = try #require(
        try Store.restore(from: folder.backup, to: folder.diary).previous)
    #expect(try Data(contentsOf: previous) == data)
}

@Test func nebendateienOhneTagebuchWerdenGesichert() throws {
    let folder = try Folder()
    try folder.filledStore().backup(to: folder.backup)
    for exists in [true, false] {
        let diary = folder.url.appending(path: "rest-\(exists).sqlite")
        if exists { try Data().write(to: diary) }
        let rest = Data("Rest".utf8)
        try rest.write(to: URL(filePath: diary.path + "-journal"))
        let previous = try #require(
            try Store.restore(from: folder.backup, to: diary).previous)
        #expect(try Data(contentsOf: URL(filePath: previous.path + "-journal")) == rest)
        #expect(try Store(url: diary).list().count == 3)
    }
}

@Test(arguments: ["Pipe", "Ordner"])
func nurNormaleDateienSindErlaubt(kind: String) throws {
    let folder = try Folder()
    try folder.filledStore().backup(to: folder.backup)
    let other = folder.url.appending(path: "anders")
    if kind == "Pipe" {
        try #require(mkfifo(other.path, 0o600) == 0)
    } else {
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
    }
    let reason = kind == "Pipe" ? "Das ist keine normale Datei." : "Das ist ein Ordner."
    let expected = StoreError.fileAccess(other.path, reason: reason)
    #expect(throws: expected) { try Store.restore(from: other, to: folder.diary) }
    #expect(throws: expected) { try Store.restore(from: folder.backup, to: other) }
    #expect(throws: expected) { try Store(existing: other) }
}

@Test func sicherungImWALModusStelltDasTagebuchNichtUm() throws {
    let folder = try Folder()
    let expected = try folder.filledStore().changes(since: 0)
    let live = folder.url.appending(path: "wal.sqlite")
    try FileManager.default.copyItem(at: folder.diary, to: live)
    // Der Name des Projekts steht nur im WAL, solange die Verbindung offen ist.
    let queue = try DatabaseQueue(path: live.path)
    try queue.writeWithoutTransaction {
        try $0.execute(
            sql: "PRAGMA journal_mode = WAL; UPDATE entry SET project = 'WAL' WHERE number = 1")
    }
    for suffix in ["", "-wal"] {
        try FileManager.default.copyItem(
            atPath: live.path + suffix, toPath: folder.backup.path + suffix)
    }
    _ = try Store.restore(from: folder.backup, to: folder.diary)
    let store = try Store(url: folder.diary)
    #expect(try store.changes(since: 0).count == expected.count)
    #expect(try store.changes(since: 0).first?.entry.project == "WAL")
    let mode = try store.database.read { try String.fetchOne($0, sql: "PRAGMA journal_mode") }
    #expect(mode == "delete")
}

@Test func gesperrtesTagebuchWirdVerstaendlichGemeldet() throws {
    let folder = try Folder()
    let store = try folder.filledStore()
    try store.backup(to: folder.backup)
    let before = try Data(contentsOf: folder.diary)
    let names = try folder.names()
    try DatabaseQueue(path: folder.diary.path).writeWithoutTransaction { db in
        try db.execute(sql: "BEGIN IMMEDIATE")
        let error = #expect(throws: StoreError.self) {
            try Store.restore(from: folder.backup, to: folder.diary, timeout: 0.1)
        }
        #expect(error?.localizedDescription.contains("anderes Programm benutzt sie") == true)
        try db.execute(sql: "ROLLBACK")
    }
    #expect(try Data(contentsOf: folder.diary) == before)
    #expect(try folder.names() == names)
}

@Test func schreibgeschuetztesTagebuchBehaeltSeineRechte() throws {
    // root darf trotzdem schreiben, dann gibt es nichts zu melden.
    guard geteuid() != 0 else { return }
    let folder = try Folder()
    try folder.filledStore().backup(to: folder.backup)
    try FileManager.default.setAttributes(
        [.posixPermissions: 0o400], ofItemAtPath: folder.diary.path)
    #expect(throws: StoreError.fileAccess(folder.diary.path, reason: "Sie ist schreibgeschützt.")) {
        try Store.restore(from: folder.backup, to: folder.diary)
    }
    #expect(try permissions(folder.diary) == 0o400)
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

            > Tests ergänzt

            **Offen:**

            > Doku

            ### 00:00 demo (codex)

            > früher

            ## 1970-01-01

            ### 00:00 demo (manual)

            > gestern

            """)
}

@Test func markdownImTextBleibtImEintrag() {
    var first = entry("## 2020-01-01\r\n```swift\n\nlet a = 1")
    first.project = "zwei\nZeilen"
    let text = ExportFormat.markdown.markdown([first, entry("danach")], timeZone: .gmt)
    #expect(
        text.contains(
            """
            zwei Zeilen (codex)

            > ## 2020-01-01
            > ```swift
            >
            > let a = 1

            ###
            """))
}

@Test func fehlerBeimEinspielenLaesstDieKopieDesTagebuchsUnangetastet() throws {
    let folder = try Folder()
    _ = try folder.filledStore()
    try Store(existing: folder.diary).backup(to: folder.backup)
    let store = try Store(existing: folder.diary)
    try store.upsert(entry("nur im Tagebuch"))
    let expectedPrevious = try store.changes(since: 0)

    let staged = folder.url.appending(path: "neu.sqlite")
    try FileManager.default.copyItem(at: folder.backup, to: staged)
    try removeChecksum(staged)
    let new = try DatabaseQueue(path: staged.path)
    defer { try? new.close() }

    let thrown = #expect(throws: DatabaseError.self) {
        try Store.replace(
            folder.diary, diary: folder.diary, with: new, timeout: 1,
            install: { _, db in
                try db.execute(sql: "UPDATE entry SET summary = 'halb geschrieben'")
                throw DatabaseError(resultCode: .SQLITE_CORRUPT)
            })
    }
    #expect(thrown != nil)
    let previousName = try #require(
        try folder.names().first { $0.contains("-vor-restore-") })
    let previous = try Store(url: folder.url.appending(path: previousName))
    #expect(try previous.changes(since: 0) == expectedPrevious)
    #expect(try store.changes(since: 0).contains { $0.entry.summary == "halb geschrieben" })
}

@Test func abgeschnitteneDateiWirdAuchMitWALAbgelehnt() throws {
    let folder = try Folder()
    _ = try folder.filledStore()
    let live = folder.url.appending(path: "wal.sqlite")
    try FileManager.default.copyItem(at: folder.diary, to: live)
    let queue = try DatabaseQueue(path: live.path)
    defer { try? queue.close() }
    try queue.writeWithoutTransaction {
        try $0.execute(
            sql: "PRAGMA journal_mode = WAL; UPDATE entry SET project = 'WAL' WHERE number = 1")
    }
    let source = folder.url.appending(path: "kaputt.sqlite")
    for suffix in ["", "-wal"] {
        try FileManager.default.copyItem(atPath: live.path + suffix, toPath: source.path + suffix)
    }
    let original = try Data(contentsOf: source)
    try original.dropLast(100).write(to: source)

    #expect(throws: StoreError.self) { _ = try BackupFile(reading: source) }
    let before = try Data(contentsOf: folder.diary)
    #expect(throws: StoreError.self) { _ = try Store.restore(from: source, to: folder.diary) }
    #expect(try Data(contentsOf: folder.diary) == before)
}

@Test func sicherungMitPruefsummeUndWALWirdAbgelehnt() throws {
    let folder = try Folder()
    _ = try folder.filledStore()
    let live = folder.url.appending(path: "wal.sqlite")
    try FileManager.default.copyItem(at: folder.diary, to: live)
    let queue = try DatabaseQueue(path: live.path)
    defer { try? queue.close() }
    try queue.writeWithoutTransaction {
        try $0.execute(
            sql: "PRAGMA journal_mode = WAL; UPDATE entry SET project = 'WAL' WHERE number = 1")
    }
    try FileManager.default.copyItem(atPath: live.path, toPath: folder.backup.path)
    try BackupFile.addChecksum(to: folder.backup.path)
    try FileManager.default.copyItem(
        atPath: live.path + "-wal", toPath: folder.backup.path + "-wal")

    let before = try Data(contentsOf: folder.diary)
    #expect(throws: StoreError.checksumMismatch(folder.backup.path)) {
        _ = try Store.restore(from: folder.backup, to: folder.diary)
    }
    #expect(try Data(contentsOf: folder.diary) == before)
    #expect(try folder.names().contains { $0.contains("-vor-restore-") } == false)
}

@Test func pruefsummeZweimalAnhaengenAendertNichts() throws {
    let folder = try Folder()
    let store = try folder.filledStore()
    try store.backup(to: folder.backup)
    let before = try Data(contentsOf: folder.backup)
    try BackupFile.addChecksum(to: folder.backup.path)
    #expect(try Data(contentsOf: folder.backup) == before)
    let target = folder.url.appending(path: "neu.sqlite")
    #expect(try Store.restore(from: folder.backup, to: target).hasChecksum)
}

@Test func pruefsummeWirdNichtMitWALGeschrieben() throws {
    let folder = try Folder()
    try folder.filledStore().backup(to: folder.backup)
    try removeChecksum(folder.backup)
    try Data("Änderung".utf8).write(to: URL(filePath: folder.backup.path + "-wal"))
    #expect(
        throws: StoreError.fileAccess(
            folder.backup.path + "-wal", reason: "Darin stehen noch nicht übernommene Änderungen.")
    ) {
        try BackupFile.addChecksum(to: folder.backup.path)
    }
}

@Test func vorhandenePruefsummeWirdMitWALAbgelehnt() throws {
    let folder = try Folder()
    try folder.filledStore().backup(to: folder.backup)
    let before = try Data(contentsOf: folder.backup)
    try Data("Änderung".utf8).write(to: URL(filePath: folder.backup.path + "-wal"))

    #expect(throws: StoreError.checksumMismatch(folder.backup.path)) {
        _ = try BackupFile(reading: folder.backup)
    }
    #expect(
        throws: StoreError.fileAccess(
            folder.backup.path + "-wal", reason: "Darin stehen noch nicht übernommene Änderungen.")
    ) {
        try BackupFile.addChecksum(to: folder.backup.path)
    }
    #expect(try Data(contentsOf: folder.backup) == before)
}

private final class ReaderResult: @unchecked Sendable {
    var value: Result<Void, any Error>?
}

@Test func legitimerTeilcheckpointMitWALWirdWiederhergestellt() throws {
    let folder = try Folder()
    let live = folder.url.appending(path: "teil.sqlite")
    let snapshot = folder.url.appending(path: "teil-sicherung.sqlite")
    let target = folder.url.appending(path: "ziel.sqlite")
    do {
        let store = try Store(url: live)
        for index in 0..<20 {
            try store.upsert(
                entry(
                    "Eintrag \(index)",
                    at: Date(timeIntervalSinceReferenceDate: 800_000_000 + Double(index))))
        }
    }

    let writer = try DatabaseQueue(path: live.path)
    try writer.writeWithoutTransaction { db in
        try db.execute(sql: "PRAGMA journal_mode = WAL")
        try db.execute(sql: "PRAGMA wal_autocheckpoint = 0")
    }
    let numbers = try writer.read { db in
        try Int64.fetchAll(db, sql: "SELECT number FROM entry ORDER BY number")
    }
    let first = String(repeating: "A", count: 3_000)
    try writer.write { db in
        for number in numbers.prefix(4) {
            try db.execute(
                sql: "UPDATE entry SET summary = ? WHERE number = ?", arguments: [first, number])
        }
    }

    let reader = try DatabaseQueue(path: live.path)
    let started = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let readerDone = DispatchSemaphore(value: 0)
    let readerResult = ReaderResult()
    Thread.detachNewThread {
        readerResult.value = Result {
            try reader.writeWithoutTransaction { db in
                try db.execute(sql: "BEGIN DEFERRED")
                _ = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM entry")
                started.signal()
                guard release.wait(timeout: .now() + .seconds(10)) == .success else {
                    throw StoreError.fileAccess(live.path, reason: "Leser wurde nicht freigegeben.")
                }
                try db.execute(sql: "COMMIT")
            }
        }
        readerDone.signal()
    }
    defer { release.signal() }
    try #require(started.wait(timeout: .now() + .seconds(10)) == .success)

    let second = String(repeating: "B", count: 3_000)
    try writer.write { db in
        for number in numbers.dropFirst(4) {
            try db.execute(
                sql: "UPDATE entry SET summary = ? WHERE number = ?", arguments: [second, number])
        }
    }
    try writer.writeWithoutTransaction { db in
        try db.execute(sql: "PRAGMA wal_checkpoint(PASSIVE)")
    }
    for suffix in ["", "-wal"] {
        try FileManager.default.copyItem(
            atPath: live.path + suffix, toPath: snapshot.path + suffix)
    }
    let expected = try Store(existing: live).changes(since: 0)
    release.signal()
    try #require(readerDone.wait(timeout: .now() + .seconds(10)) == .success)
    try #require(readerResult.value).get()

    let raw = try Data(contentsOf: snapshot)
    let rawPageSize = Int(raw[16]) << 8 | Int(raw[17])
    let pageSize = rawPageSize == 1 ? 65_536 : rawPageSize
    let declaredPages = raw[28..<32].reduce(0) { $0 << 8 | Int($1) }
    let changeCounter = raw[24..<28].reduce(0) { $0 << 8 | Int($1) }
    let versionValidFor = raw[92..<96].reduce(0) { $0 << 8 | Int($1) }
    #expect(changeCounter == versionValidFor && declaredPages > 0)
    #expect(raw.count % pageSize == 0)
    #expect(raw.count != declaredPages * pageSize)
    #expect(!(try Data(contentsOf: URL(filePath: snapshot.path + "-wal")).isEmpty))

    let restored = try Store.restore(from: snapshot, to: target)
    #expect(!restored.hasChecksum)
    #expect(try Store(existing: target).changes(since: 0) == expected)
}

@Test(arguments: [false, true])
func veralteteSeitenzahlImKopfWirdUeberDenDateiinhaltErkannt(mitPruefsumme: Bool) throws {
    let folder = try Folder()
    let expected = try folder.filledStore().changes(since: 0)
    var data = try Data(contentsOf: folder.diary)
    data.replaceSubrange(28..<32, with: Data(count: 4))
    data.replaceSubrange(92..<96, with: Data(repeating: 0xFF, count: 4))
    let copy = folder.url.appending(path: "alt.sqlite")
    try data.write(to: copy)
    if mitPruefsumme { try BackupFile.addChecksum(to: copy.path) }

    let parsed = try BackupFile(reading: copy)
    #expect(parsed.hasChecksum == mitPruefsumme)
    #expect(parsed.database == data)
    let target = folder.url.appending(path: "ziel.sqlite")
    #expect(try Store.restore(from: copy, to: target).hasChecksum == mitPruefsumme)
    #expect(try Store(url: target).changes(since: 0) == expected)
}

@Test func neueDateiSchliesstSichVorKindprozessen() throws {
    let folder = try Folder()
    let path = folder.url.appending(path: "neu").path
    let descriptor = try createNew(path)
    defer { close(descriptor) }
    let flags = fcntl(descriptor, F_GETFD)
    #expect(flags >= 0 && flags & FD_CLOEXEC != 0)
}

@Test func markdownExportHaengtKeineLeereZitatzeileAn() {
    var first = entry("Text\n")
    first.openItems = "Punkt\n"
    let text = ExportFormat.markdown.markdown([first], timeZone: .gmt)
    #expect(text.hasSuffix("> Text\n\n**Offen:**\n\n> Punkt\n"))
}
