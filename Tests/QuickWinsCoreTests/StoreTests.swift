import Foundation
import GRDB
import Testing

@testable import QuickWinsCore

/// Eigener Ordner je Test, wird am Ende gelöscht.
private final class TemporaryDiary {
    let folder = FileManager.default.temporaryDirectory.appending(path: "quickwins-\(UUID())")
    var file: URL { folder.appending(path: "tagebuch.sqlite") }

    func open() throws -> Store { try Store(url: file) }

    deinit { try? FileManager.default.removeItem(at: folder) }
}

private func entry(
    _ summary: String = "erledigt", session: String? = nil, source: Source = .codex,
    project: String = "demo", at seconds: TimeInterval = 1_000
) -> Entry {
    Entry(
        createdAt: Date(timeIntervalSince1970: seconds), source: source, sessionID: session,
        project: project, summary: summary)
}

private func permissions(_ path: String) throws -> Int? {
    try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
}

@Test func eintragUeberstehtNeustartUnveraendert() throws {
    let diary = TemporaryDiary()
    let original = Entry(
        createdAt: Date(), source: .hermes, sessionID: "s", project: "demo", summary: "Größe 🎉",
        openItems: "Rest")
    try diary.open().upsert(original)
    #expect(try diary.open().get(original.id) == original)
}

@Test func gleicheSitzungAktualisiertDenEintrag() throws {
    let diary = TemporaryDiary()
    let store = try diary.open()
    let first = try store.upsert(entry("alt", session: "s", at: 1_000))
    let second = try store.upsert(entry("neu", session: "s", at: 2_000))
    try store.upsert(entry("andere Quelle", session: "s", source: .pi, at: 500))

    #expect(second.id == first.id)
    #expect(second.createdAt == first.createdAt)
    #expect(second.updatedAt == Date(timeIntervalSince1970: 2_000))
    #expect(try store.list().map(\.summary) == ["neu", "andere Quelle"])
}

@Test(arguments: [nil, ""])
func manuelleEintraegeBleibenGetrennt(sessionID: String?) throws {
    let diary = TemporaryDiary()
    let store = try diary.open()
    let first = entry("eins", session: sessionID, source: .manual)
    try store.upsert(first)
    try store.upsert(entry("zwei", session: sessionID, source: .manual))
    var sameID = first
    sameID.summary = "überschrieben"
    #expect(throws: (any Error).self) { try store.upsert(sameID) }

    #expect(Set(try store.list().map(\.summary)) == ["eins", "zwei"])
}

@Test func aenderungVonHandWirdGespeichert() throws {
    let diary = TemporaryDiary()
    let store = try diary.open()
    let original = try store.upsert(entry("alt", session: "s", project: "alt", at: 1_000))
    var edited = original
    edited.createdAt = Date(timeIntervalSince1970: 500)
    edited.project = "neues Projekt"
    edited.summary = "neuer Text"
    edited.openItems = "neuer Rest"
    try store.update(edited)

    let saved = try #require(try store.get(original.id))
    #expect(saved.createdAt == edited.createdAt)
    #expect(saved.project == "neues Projekt")
    #expect(saved.summary == "neuer Text")
    #expect(saved.openItems == "neuer Rest")
    #expect(saved.updatedAt > original.updatedAt)
    #expect(saved.isEditedByHand)
}

@Test func automatikLaesstHandarbeitUnveraendert() throws {
    let diary = TemporaryDiary()
    let store = try diary.open()
    var edited = try store.upsert(entry("automatisch", session: "geändert"))
    edited.summary = "von Hand"
    edited.source = .pi
    edited.sessionID = "andere"
    let saved = try store.update(edited)
    #expect(saved.isEditedByHand)
    #expect(saved.source == .codex)
    #expect(saved.sessionID == "geändert")
    let deleted = try store.upsert(entry("weg", session: "gelöscht"))
    try store.delete(deleted.id)
    let before = try store.changes(since: 0)

    #expect(try store.upsert(entry("wieder automatisch", session: "geändert")) == saved)
    try store.upsert(entry("wieder da", session: "gelöscht"))

    #expect(try store.changes(since: 0) == before)
    #expect(try store.list() == [saved])
}

@Test func geloeschteEintraegeStehenNurInDenAenderungen() throws {
    let diary = TemporaryDiary()
    let store = try diary.open()
    let kept = try store.upsert(entry("bleibt", session: "a"))
    // Länger als eine Seite: Nur mit secure_delete = ON werden auch frei gewordene Seiten geleert.
    let long = String(repeating: "streng geheim ", count: 2_000)
    var secret = entry(long, session: "b", project: "Projekt Adler")
    secret.openItems = "Rest vertraulich"
    let deleted = try store.upsert(secret)
    try store.delete(deleted.id)

    #expect(try store.list() == [kept])
    #expect(try store.get(deleted.id) == nil)
    let marker = try #require(try store.changes(since: 2).first?.entry)
    #expect(marker.id == deleted.id)
    #expect(marker.deletedAt != nil)
    #expect(marker.isEditedByHand)
    #expect([marker.project, marker.summary, marker.openItems] == ["", "", ""])
    let bytes = try Data(contentsOf: diary.file)
    for text in [secret.project, "streng geheim", secret.openItems] {
        #expect(bytes.range(of: Data(text.utf8)) == nil)
    }
    #expect(throws: StoreError.notFound(deleted.id)) { try store.delete(deleted.id) }
    #expect(throws: StoreError.notFound(deleted.id)) { try store.update(deleted) }
}

@Test func aenderungenFolgenDerNummerStattDerUhr() throws {
    let diary = TemporaryDiary()
    let store = try diary.open()
    try store.upsert(entry("a", session: "a", at: 9_000))
    try store.upsert(entry("b", session: "b", at: 9_000))
    let known = try #require(try store.changes(since: 0).last?.number)
    try store.upsert(entry("a mit alter Uhr", session: "a", at: 1))

    let changes = try store.changes(since: known)
    #expect(changes.map(\.entry.summary) == ["a mit alter Uhr"])
    #expect(changes.map(\.number) == [known + 1])
    #expect(try store.changes(since: known + 1).isEmpty)
}

@Test func zweiProzesseVerlierenKeinenEintrag() async throws {
    let diary = TemporaryDiary()
    try FileManager.default.createDirectory(at: diary.folder, withIntermediateDirectories: true)
    let folder = diary.folder.path

    // Die Kindprozesse legen die Datei auch gleichzeitig an.
    async let first: Void = writeInChildProcess("a", waitingFor: "b", folder: folder)
    async let second: Void = writeInChildProcess("b", waitingFor: "a", folder: folder)
    _ = await (first, second)

    let store = try diary.open()
    let expected = ["a", "b"].flatMap { name in (1...100).map { "\(name)-\($0)" } }
    #expect(Set(try store.list().map(\.summary)) == Set(expected))
    #expect(try store.changes(since: 0).map(\.number) == Array(1...200))
}

private func writeInChildProcess(_ name: String, waitingFor other: String, folder: String) async {
    await #expect(processExitsWith: .success) {
        [name = name as String, other = other as String, folder = folder as String] in
        let folder = URL(filePath: folder)
        try Data().write(to: folder.appending(path: name))
        let deadline = Date(timeIntervalSinceNow: 30)
        while !FileManager.default.fileExists(atPath: folder.appending(path: other).path) {
            try #require(Date() < deadline)
            usleep(1_000)
        }
        let store = try Store(url: folder.appending(path: "tagebuch.sqlite"))
        for number in 1...100 {
            let text = "\(name)-\(number)"
            try store.upsert(
                Entry(source: .codex, sessionID: text, project: "demo", summary: text))
        }
    }
}

@Test func dateienSindNurFuerDenEigenenBenutzerLesbar() throws {
    let diary = TemporaryDiary()
    let store = try diary.open()
    try store.upsert(entry())
    #expect(try permissions(diary.folder.path) == 0o700)
    #expect(try permissions(diary.file.path) == 0o600)

    // Nebendateien gibt es nur, solange eine Verbindung schreibt oder WAL eingeschaltet ist.
    let writer = try DatabaseQueue(path: diary.file.path)
    try writer.write { db in
        try db.execute(sql: "UPDATE entry SET summary = 'x'")
        #expect(try permissions(diary.file.path + "-journal") == 0o600)
    }
    try writer.writeWithoutTransaction { try $0.execute(sql: "PRAGMA journal_mode = WAL") }
    try store.upsert(entry())
    #expect(try permissions(diary.file.path + "-wal") == 0o600)
    #expect(try permissions(diary.file.path + "-shm") == 0o600)
}

@Test func vorhandeneDateiWirdBeimOeffnenAuf0600Beschraenkt() throws {
    let diary = TemporaryDiary()
    try diary.open().upsert(entry("vorher"))
    try makeReadableForOthers(diary.file)
    #expect(try permissions(diary.file.path) == 0o644)

    let store = try diary.open()
    #expect(try permissions(diary.file.path) == 0o600)
    try store.upsert(entry("nachher", session: "s"))
    #expect(try permissions(diary.file.path) == 0o600)
}

@Test func vorhandeneNebendateienWerdenAuf0600Beschraenkt() throws {
    let diary = TemporaryDiary()
    try diary.open().upsert(entry())
    try DatabaseQueue(path: diary.file.path).writeWithoutTransaction {
        try $0.execute(sql: "PRAGMA journal_mode = WAL")
    }
    try makeReadableForOthers(diary.file)
    let link = diary.folder.appending(path: "link.sqlite")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: diary.file)

    let store = try Store(url: link)
    for suffix in ["", "-wal", "-shm"] {
        #expect(try permissions(diary.file.path + suffix) == 0o600)
    }
    #expect(try store.list().count == 1)
}

// Mit Inhalt lehnt SQLite einen Symlink bei -journal und -wal schon selbst ab.
@Test(arguments: [("-journal", ""), ("-wal", ""), ("-shm", ""), ("-shm", "fremder Inhalt")])
func symlinkStattNebendateiLaesstDasZielUnveraendert(suffix: String, content: String) throws {
    let diary = TemporaryDiary()
    try diary.open().upsert(entry())
    let foreign = diary.folder.appending(path: "fremd.txt")
    try Data(content.utf8).write(to: foreign)
    try makeReadableForOthers(foreign)
    try FileManager.default.createSymbolicLink(
        atPath: diary.file.path + suffix, withDestinationPath: foreign.path)
    try makeReadableForOthers(diary.file)

    #expect(try diary.open().list().count == 1)
    #expect(try permissions(diary.file.path) == 0o600)
    #expect(try permissions(foreign.path) == 0o644)
    #expect(try Data(contentsOf: foreign) == Data(content.utf8))
}

@Test func ordnerStattNebendateiBehaeltSeineRechte() throws {
    let diary = TemporaryDiary()
    try diary.open().upsert(entry())
    let folder = diary.file.path + "-shm"
    try FileManager.default.createDirectory(
        atPath: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o755])

    #expect(try diary.open().list().count == 1)
    #expect(try permissions(folder) == 0o755)
}

@Test func passendeRechteWerdenNichtNeuGesetzt() throws {
    let diary = TemporaryDiary()
    try diary.open().upsert(entry())
    let before = try statusChange(diary.file)
    usleep(50_000)
    _ = try diary.open()
    // chmod ändert diese Zeit auch dann, wenn die Rechte gleich bleiben.
    #expect(try statusChange(diary.file) == before)
}

private func makeReadableForOthers(_ file: URL) throws {
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
}

private func statusChange(_ file: URL) throws -> [Int] {
    var info = stat()
    try #require(stat(file.path, &info) == 0)
    #if canImport(Darwin)
        return [info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec]
    #else
        return [info.st_ctim.tv_sec, info.st_ctim.tv_nsec]
    #endif
}

@Test func neuereSchemaversionWirdUnveraendertAbgelehnt() throws {
    let diary = TemporaryDiary()
    try diary.open().upsert(entry())
    try DatabaseQueue(path: diary.file.path).writeWithoutTransaction {
        #expect(try Int.fetchOne($0, sql: "PRAGMA user_version") == 1)
        try $0.execute(sql: "PRAGMA user_version = 2")
    }
    try makeReadableForOthers(diary.file)
    let before = try Data(contentsOf: diary.file)

    let error = #expect(throws: StoreError.newerSchema(2)) { try diary.open() }
    #expect(error?.localizedDescription.contains("neueren Version") == true)
    #expect(try Data(contentsOf: diary.file) == before)
    #expect(try permissions(diary.file.path) == 0o644)
}

@Test func symlinkOhneZielWirdAbgelehnt() throws {
    let diary = TemporaryDiary()
    try FileManager.default.createDirectory(at: diary.folder, withIntermediateDirectories: true)
    let target = diary.folder.appending(path: "ziel.sqlite")
    try FileManager.default.createSymbolicLink(at: diary.file, withDestinationURL: target)

    let error = #expect(throws: StoreError.missingLinkTarget(diary.file.path)) {
        try diary.open()
    }
    #expect(error?.localizedDescription.contains(diary.file.path) == true)
    #expect(!FileManager.default.fileExists(atPath: target.path))

    try Store(url: target).upsert(entry("über den Symlink"))
    #expect(try diary.open().list().map(\.summary) == ["über den Symlink"])
}

@Test func neuesTagebuchTraegtDieKennung() throws {
    let diary = TemporaryDiary()
    try diary.open().upsert(entry())
    // Fester Wert: Ändert er sich, lassen sich vorhandene Tagebücher nicht mehr öffnen.
    let applicationID = try DatabaseQueue(path: diary.file.path).read {
        try Int.fetchOne($0, sql: "PRAGMA application_id")
    }
    #expect(applicationID == 0x5157_494E)
    #expect(try diary.open().list().count == 1)
}

@Test func dateiOhneKennungWirdAuchMitTabelleEntryAbgelehnt() throws {
    let diary = TemporaryDiary()
    try diary.open().upsert(entry())
    try DatabaseQueue(path: diary.file.path).writeWithoutTransaction {
        try $0.execute(sql: "PRAGMA application_id = 0")
        #expect(try Int.fetchOne($0, sql: "PRAGMA user_version") == 1)
    }
    try makeReadableForOthers(diary.file)
    let before = try Data(contentsOf: diary.file)

    #expect(throws: StoreError.foreignDatabase(diary.file.path)) { try diary.open() }
    #expect(try Data(contentsOf: diary.file) == before)
    #expect(try permissions(diary.file.path) == 0o644)
}

@Test func abgebrochenesAnlegenLaesstSichWiederholen() async throws {
    let diary = TemporaryDiary()
    try FileManager.default.createDirectory(at: diary.folder, withIntermediateDirectories: true)
    let path = diary.file.path
    await #expect(processExitsWith: .signal(SIGKILL)) { [path = path as String] in
        try DatabaseQueue(path: path).write { db in
            // Mit diesen zwei Werten landen Seiten schon vor dem Abbruch in der Datei.
            try db.execute(
                sql: """
                    PRAGMA cache_size = 1;
                    PRAGMA cache_spill = 1;
                    CREATE TABLE entry (x);
                    PRAGMA application_id = 1364674894;
                    PRAGMA user_version = 1;
                    WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 100)
                    INSERT INTO entry SELECT randomblob(4000) FROM n;
                    """)
            kill(getpid(), SIGKILL)
            // Das Signal wirkt nicht sofort. Ohne die Schleife liefe die Transaktion weiter und würde bestätigt.
            while true { sleep(1) }
        }
    }
    #expect(try !Data(contentsOf: diary.file).isEmpty)
    #expect(FileManager.default.fileExists(atPath: path + "-journal"))

    try diary.open().upsert(entry())
    #expect(try diary.open().list().count == 1)
}

@Test(arguments: [
    "CREATE TABLE fremd (x)",
    "CREATE TABLE fremd (x); PRAGMA user_version = 1",
    "CREATE TABLE fremd (x); PRAGMA user_version = 7",
    "CREATE TABLE fremd (x); PRAGMA application_id = 1364674894",
    "CREATE TABLE fremd (x); PRAGMA application_id = 1364674894; PRAGMA user_version = 1",
    "CREATE TABLE entry (x); PRAGMA application_id = 1364674894",
    "CREATE VIEW entry AS SELECT 1; PRAGMA application_id = 1364674894; PRAGMA user_version = 1",
    "PRAGMA user_version = 1",
    "PRAGMA application_id = 1",
])
func fremdeDatenbankWirdUnveraendertAbgelehnt(sql: String) throws {
    let diary = TemporaryDiary()
    try FileManager.default.createDirectory(at: diary.folder, withIntermediateDirectories: true)
    try DatabaseQueue(path: diary.file.path).write {
        try $0.execute(sql: sql)
    }
    try makeReadableForOthers(diary.file)
    let before = try Data(contentsOf: diary.file)

    let error = #expect(throws: StoreError.foreignDatabase(diary.file.path)) { try diary.open() }
    #expect(error?.localizedDescription.contains("kein Tagebuch") == true)
    #expect(try Data(contentsOf: diary.file) == before)
    #expect(try permissions(diary.file.path) == 0o644)
}

@Test(arguments: [false, true])
func leereDateiWirdZumTagebuch(withIdentifier: Bool) throws {
    let diary = TemporaryDiary()
    try FileManager.default.createDirectory(at: diary.folder, withIntermediateDirectories: true)
    try Data().write(to: diary.file)
    if withIdentifier {
        try DatabaseQueue(path: diary.file.path).writeWithoutTransaction {
            try $0.execute(sql: "PRAGMA application_id = 1364674894")
        }
    }
    try makeReadableForOthers(diary.file)
    let store = try diary.open()
    #expect(try permissions(diary.file.path) == 0o600)
    try store.upsert(entry())
    #expect(try store.list().count == 1)
}

@Test(arguments: ["100 %", "l'été", "a_b", #"C:\neu"#, "\"x\"", "ÖFFNEN"])
func sucheFindetGenauDenText(text: String) throws {
    let diary = TemporaryDiary()
    let store = try diary.open()
    for summary in ["100 % fertig", "100 Tests", "l'été", "a_b", "axb", #"C:\neu"#, "\"x\""] {
        try store.upsert(entry(summary))
    }
    var open = entry("ohne")
    open.openItems = "Datei öffnen"
    try store.upsert(open)

    let found = try store.list(text: text)
    #expect(found.count == 1)
    let content = try #require(found.first.map { $0.summary + $0.openItems })
    #expect(content.lowercased().contains(text.lowercased()))
}

@Test func listeFiltertUndSortiertNeuesteZuerst() throws {
    let diary = TemporaryDiary()
    let store = try diary.open()
    try store.upsert(entry("alt", project: "x", at: 100))
    try store.upsert(entry("neu", project: "x'%", at: 300))
    try store.upsert(entry("mitte", source: .pi, project: "x", at: 200))
    let day = Date(timeIntervalSince1970: 100)..<Date(timeIntervalSince1970: 300)

    #expect(try store.list().map(\.summary) == ["neu", "mitte", "alt"])
    #expect(try store.list(createdIn: day).map(\.summary) == ["mitte", "alt"])
    #expect(try store.list(project: "x").map(\.summary) == ["mitte", "alt"])
    #expect(try store.list(project: "x'%").map(\.summary) == ["neu"])
    #expect(try store.list(source: .pi).map(\.summary) == ["mitte"])
    #expect(try store.list(createdIn: day, project: "x", source: .codex, text: "AL").count == 1)
    #expect(try store.list(text: "").count == 3)
}

/// Blättert bis zum Ende und ruft zwischen den Seiten `between` auf.
private func pages(
    _ store: Store, limit: Int, text: String? = nil, between: () throws -> Void = {}
) throws -> [[String]] {
    var result: [[String]] = []
    var position: Store.Page.Position?
    repeat {
        let page = try store.page(limit: limit, after: position, text: text)
        result.append(page.entries.map(\.summary))
        position = page.next
        try between()
    } while position != nil && result.count < 100
    return result
}

@Test func blaetternLiefertAllesGenauEinmal() throws {
    let diary = TemporaryDiary()
    let store = try diary.open()
    #expect(try pages(store, limit: 2) == [[]])
    for number in 1...4 { try store.upsert(entry("\(number)", at: Double(number))) }
    let deleted = try store.upsert(entry("gelöscht", at: 2.5))
    try store.delete(deleted.id)
    // Genau volle letzte Seite: danach folgt keine leere mehr.
    #expect(try pages(store, limit: 2) == [["4", "3"], ["2", "1"]])
    #expect(try pages(store, limit: 3) == [["4", "3", "2"], ["1"]])
}

@Test func neueUndGeaenderteEintraegeStoerenDasBlaetternNicht() throws {
    let diary = TemporaryDiary()
    let store = try diary.open()
    // Alle zur gleichen Zeit: Hier entscheidet nur noch die Kennung.
    for number in 1...7 { try store.upsert(entry("\(number)", session: "\(number)", at: 0.1)) }
    let seen = try pages(store, limit: 2) {
        try store.upsert(entry("neu", at: 5_000))
        for number in 1...7 { try store.upsert(entry("\(number)", session: "\(number)", at: 9)) }
    }
    #expect(seen.flatMap { $0 }.sorted() == (1...7).map(String.init))
}

@Test func blaetternDurchSuchtrefferUeberspringtAnderes() throws {
    let diary = TemporaryDiary()
    let store = try diary.open()
    for number in 1...9 {
        try store.upsert(entry(number % 3 == 0 ? "ÖFFNEN \(number)" : "x", at: Double(number)))
    }
    #expect(
        try pages(store, limit: 2, text: "öffnen") == [["ÖFFNEN 9", "ÖFFNEN 6"], ["ÖFFNEN 3"]])
}
