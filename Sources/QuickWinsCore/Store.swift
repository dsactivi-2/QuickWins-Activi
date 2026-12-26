import Foundation
import GRDB

public enum StoreError: LocalizedError, Equatable {
    case newerSchema(Int)
    case notFound(UUID)
    case missingLinkTarget(String)
    case foreignDatabase(String)
    case noDiary(String)
    case emptyFile(String)
    case damaged(String)
    case checksumMismatch(String)
    case sameFile(String)
    case fileExists(String)
    case fileAccess(String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .newerSchema(let version):
            "Das Tagebuch stammt aus einer neueren Version von QuickWins (Schema \(version)). "
                + "Bitte QuickWins aktualisieren. QuickWins hat nichts daran geändert."
        case .notFound(let id):
            "Es gibt keinen Eintrag mit der Kennung \(id)."
        case .missingLinkTarget(let path):
            "\(path) ist ein Symlink, dessen Ziel fehlt. Bitte den Symlink korrigieren oder löschen."
        case .foreignDatabase(let path):
            "\(path) ist kein Tagebuch von QuickWins, sondern eine andere SQLite-Datei. "
                + "QuickWins hat nichts daran geändert."
        case .noDiary(let path):
            "Es gibt noch kein Tagebuch unter \(path)."
        case .emptyFile(let path):
            "\(path) ist leer und keine Sicherung. QuickWins hat nichts geändert."
        case .damaged(let path):
            "\(path) ist beschädigt oder kein Tagebuch von QuickWins. QuickWins hat nichts geändert."
        case .checksumMismatch(let path):
            "\(path) ist beschädigt oder wurde nach dem Sichern geändert. "
                + "QuickWins hat das Tagebuch nicht geändert."
        case .sameFile(let path):
            "\(path) ist das Tagebuch selbst. Bitte eine Sicherung angeben."
        case .fileExists(let path):
            "\(path) gibt es schon. Bitte einen anderen Namen wählen, QuickWins überschreibt nichts."
        case .fileAccess(let path, let reason):
            "\(path) lässt sich nicht lesen oder schreiben: \(reason)"
        }
    }
}

/// Ein Tagebuch, genau eine SQLite-Datei. Mehrere Prozesse dürfen sie gleichzeitig öffnen.
public struct Store: Sendable {
    /// Stand eines Eintrags nach seiner letzten Änderung. Bei gelöschten ist `deletedAt` gesetzt.
    public struct Change: Equatable, Sendable {
        public var number: Int64
        public var entry: Entry
    }

    private static let schemaVersion = 1
    /// Kennung im Dateikopf, "QWIN" in ASCII. Bleibt für immer gleich.
    private static let applicationID = 0x5157_494E
    let database: DatabaseQueue

    private static let schema = """
        CREATE TABLE entry (
            id BLOB PRIMARY KEY NOT NULL,
            number INTEGER NOT NULL UNIQUE,
            createdAt REAL NOT NULL,
            updatedAt REAL NOT NULL,
            deletedAt REAL,
            source TEXT NOT NULL,
            sessionID TEXT,
            project TEXT NOT NULL,
            summary TEXT NOT NULL,
            openItems TEXT NOT NULL,
            isEditedByHand INTEGER NOT NULL,
            UNIQUE (source, sessionID)
        );
        PRAGMA application_id = \(applicationID);
        PRAGMA user_version = \(schemaVersion);
        """

    public init(url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        // Neu mit 0600 anlegen, SQLite überträgt die Rechte auf seine Nebendateien.
        // O_EXCL: Eine vorhandene Datei hier zu öffnen und zu schließen löst die Sperren von SQLite.
        // 0600 nicht lockern: Kein Test bemerkt das, weil die Rechte später noch gesetzt werden.
        let descriptor = open(url.path, O_CREAT | O_EXCL | O_RDWR, 0o600)
        if descriptor >= 0 {
            close(descriptor)
        } else if errno != EEXIST {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        } else if !FileManager.default.fileExists(atPath: url.path) {
            // Symlink ohne Ziel: SQLite würde das Ziel für andere lesbar anlegen.
            throw StoreError.missingLinkTarget(url.path)
        }

        var configuration = Configuration()
        configuration.busyMode = .timeout(30)
        configuration.prepareDatabase { db in
            // Überschreibt gelöschten Inhalt in der Datei. Einzelne Bruchstücke können trotzdem
            // stehen bleiben, erst nach VACUUM waren keine mehr messbar, siehe ADR 0003.
            try db.execute(sql: "PRAGMA secure_delete = ON")
        }
        database = try DatabaseQueue(path: url.path, configuration: configuration)
        try database.write { try Self.migrate($0, path: url.path) }
    }

    /// Weg der Automatik: legt an oder aktualisiert anhand von `source` und `sessionID`.
    ///
    /// Von Hand geänderte und gelöschte Einträge bleiben unverändert. Beim Aktualisieren bleiben
    /// `id` und `createdAt` erhalten. Ohne `sessionID` entsteht immer ein neuer Eintrag.
    /// - Returns: der Eintrag, wie er jetzt gespeichert ist
    @discardableResult
    public func upsert(_ entry: Entry) throws -> Entry {
        var entry = entry
        if entry.sessionID?.isEmpty == true { entry.sessionID = nil }
        return try database.write { db in
            guard let sessionID = entry.sessionID,
                let existing =
                    try Row
                    .filter(Column("source") == entry.source.rawValue)
                    .filter(Column("sessionID") == sessionID)
                    .fetchOne(db)?.entry
            else {
                try Row(number: Self.nextNumber(db), entry: entry).insert(db)
                return entry
            }
            guard !existing.isEditedByHand, existing.deletedAt == nil else { return existing }
            entry.id = existing.id
            entry.createdAt = existing.createdAt
            try Row(number: Self.nextNumber(db), entry: entry).update(db)
            return entry
        }
    }

    /// Gelöschte Einträge gelten als nicht vorhanden.
    public func get(_ id: UUID) throws -> Entry? {
        try database.read { try Self.find(id, $0) }
    }

    /// Änderung von Hand. `source` und `sessionID` bleiben, damit die Sitzung erkennbar bleibt.
    /// - Returns: der Eintrag, wie er jetzt gespeichert ist
    @discardableResult
    public func update(_ entry: Entry) throws -> Entry {
        try changeByHand(entry.id) {
            $0.createdAt = entry.createdAt
            $0.project = entry.project
            $0.summary = entry.summary
            $0.openItems = entry.openItems
        }
    }

    /// Leert den Inhalt und behält eine Markierung für Automatik und Abgleich.
    public func delete(_ id: UUID) throws {
        try changeByHand(id) {
            $0.deletedAt = Date()
            $0.project = ""
            $0.summary = ""
            $0.openItems = ""
        }
    }

    /// Neueste zuerst, ohne gelöschte Einträge.
    /// - Parameters:
    ///   - createdIn: Zeitraum von `createdAt`, das Ende zählt nicht mehr dazu
    ///   - project: genauer Name
    ///   - text: wörtlicher Text in `summary` oder `openItems`, Groß- und Kleinschreibung egal
    public func list(
        createdIn: Range<Date>? = nil, project: String? = nil, source: Source? = nil,
        text: String? = nil
    ) throws -> [Entry] {
        var request = Row.filter(Column("deletedAt") == nil)
        if let createdIn {
            request =
                request
                .filter(Column("createdAt") >= createdIn.lowerBound.timeIntervalSinceReferenceDate)
                .filter(Column("createdAt") < createdIn.upperBound.timeIntervalSinceReferenceDate)
        }
        if let project { request = request.filter(Column("project") == project) }
        if let source { request = request.filter(Column("source") == source.rawValue) }
        request = request.order(Column("createdAt").desc, Column("number").desc)
        let entries = try database.read { try request.fetchAll($0) }.map(\.entry)

        guard let text, !text.isEmpty else { return entries }
        // LIKE kennt Groß- und Kleinschreibung nur für ASCII, "Öffnen" fände "öffnen" nicht.
        // shortcut: liest alle passenden Zeilen, bei spürbar langsamer Suche auf FTS5 umstellen
        return entries.filter { entry in
            [entry.summary, entry.openItems].contains {
                $0.range(of: text, options: .caseInsensitive) != nil
            }
        }
    }

    /// Alles, was nach der Nummer `since` geändert oder gelöscht wurde, älteste Änderung zuerst.
    public func changes(since: Int64) throws -> [Change] {
        try database.read {
            try Row.filter(Column("number") > since).order(Column("number")).fetchAll($0)
        }.map { Change(number: $0.number, entry: $0.entry) }
    }

    @discardableResult
    private func changeByHand(
        _ id: UUID, _ change: @Sendable (inout Entry) -> Void
    ) throws -> Entry {
        try database.write { db in
            guard var entry = try Self.find(id, db) else { throw StoreError.notFound(id) }
            change(&entry)
            entry.updatedAt = Date()
            entry.isEditedByHand = true
            try Row(number: Self.nextNumber(db), entry: entry).update(db)
            return entry
        }
    }

    private static func find(_ id: UUID, _ db: Database) throws -> Entry? {
        try Row.filter(Column("id") == id).filter(Column("deletedAt") == nil).fetchOne(db)?.entry
    }

    /// Zeilen werden nie entfernt, deshalb wird keine Nummer doppelt vergeben.
    private static func nextNumber(_ db: Database) throws -> Int64 {
        try Int64.fetchOne(db, sql: "SELECT COALESCE(MAX(number), 0) + 1 FROM entry")!
    }

    /// Läuft in einer Schreibtransaktion, damit nur ein Prozess das Schema anlegt.
    private static func migrate(_ db: Database, path: String) throws {
        let isDiary = try isDiary(db, path: path)
        // Erst hier: An abgelehnten Dateien ändert QuickWins weder Inhalt noch Rechte. SQLite selbst
        // kann beim Öffnen nach einem Absturz aufräumen und dabei Datei und Nebendateien ändern.
        try restrictPermissions(path)
        guard !isDiary else { return }
        try db.execute(sql: schema)
    }

    /// - Returns: `false` bei einer leeren Datenbank
    /// - Throws: `StoreError`, wenn die Datei fremd ist oder aus einer neueren Version stammt
    private static func isDiary(_ db: Database, path: String) throws -> Bool {
        let identifier = try Int.fetchOne(db, sql: "PRAGMA application_id")!
        let version = try Int.fetchOne(db, sql: "PRAGMA user_version")!
        let objects = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sqlite_master")!
        let hasIdentifier = identifier == applicationID
        if hasIdentifier, version > schemaVersion { throw StoreError.newerSchema(version) }
        let isEmpty = version == 0 && objects == 0 && (identifier == 0 || hasIdentifier)
        let isDiary = try hasIdentifier && version == schemaVersion && db.tableExists("entry")
        guard isEmpty || isDiary else { throw StoreError.foreignDatabase(path) }
        return isDiary
    }

    /// Prüft Kennung, Schemaversion, Spalten und jede Seite der Datei und liest jeden Eintrag.
    /// - Returns: Zahl der gelesenen Einträge, auch der gelöschten
    static func verify(_ db: Database, path: String) throws -> Int {
        guard try isDiary(db, path: path) else { throw StoreError.emptyFile(path) }
        let expected = try DatabaseQueue().write { new in
            try new.execute(sql: schema)
            return try structure(new)
        }
        guard try structure(db) == expected,
            try String.fetchOne(db, sql: "PRAGMA integrity_check(1)") == "ok"
        else { throw StoreError.damaged(path) }
        do {
            // Nicht COUNT(*): Das zählt über einen Index und übersieht Zeilen, die dort fehlen.
            var count = 0
            let rows = try Row.fetchCursor(db)
            while try rows.next() != nil { count += 1 }
            return count
        } catch {
            throw StoreError.damaged(path)
        }
    }

    /// Spalten, eindeutige Schlüssel und Trigger, unabhängig von der Schreibweise des Schemas.
    private static func structure(_ db: Database) throws -> [String] {
        try String.fetchAll(
            db,
            sql: """
                SELECT 'Spalte ' || name || ' ' || type || ' ' || "notnull" || ' ' || pk
                FROM pragma_table_info('entry')
                UNION ALL
                SELECT 'eindeutig ' || (SELECT group_concat(name) FROM pragma_index_info(list.name))
                FROM pragma_index_list('entry') AS list WHERE "unique" AND NOT partial
                UNION ALL
                SELECT 'Trigger ' || name FROM sqlite_master WHERE type = 'trigger'
                ORDER BY 1
                """)
    }
}

/// Beschränkt Datei und schon vorhandene Nebendateien auf den eigenen Benutzer, ohne sie zu öffnen.
func restrictPermissions(_ path: String) throws {
    // SQLite legt Nebendateien neben dem Ziel eines Symlinks an.
    let file = URL(filePath: path).resolvingSymlinksInPath().path
    for name in [file, file + "-journal", file + "-wal", file + "-shm"] {
        var info = stat()
        if lstat(name, &info) != 0 {
            if errno == ENOENT, name != file { continue }
        } else if name != file, info.st_mode & S_IFMT != S_IFREG {
            // Symlink, Ordner und Ähnliches: chmod träfe etwas Fremdes, SQLite nutzt sie nicht.
            // shortcut: Ein Tausch zwischen Prüfen und chmod bleibt möglich, braucht aber Schreibrecht
            // im Ordner. Dürfen das je andere Benutzer, fchmodat mit AT_SYMLINK_NOFOLLOW prüfen.
            continue
        } else if info.st_mode & 0o7777 == 0o600 || chmod(name, 0o600) == 0 {
            continue
        }
        throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: name])
    }
}

/// Tabellenzeile: ein `Entry` und die Nummer seiner letzten Änderung.
private struct Row: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "entry"

    var number: Int64
    var entry: Entry

    private enum CodingKeys: CodingKey { case number }

    init(number: Int64, entry: Entry) {
        self.number = number
        self.entry = entry
    }

    init(from decoder: any Decoder) throws {
        number = try decoder.container(keyedBy: CodingKeys.self).decode(Int64.self, forKey: .number)
        entry = try Entry(from: decoder)
    }

    func encode(to encoder: any Encoder) throws {
        try entry.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(number, forKey: .number)
    }

    // Als Zahl, weil der übliche Text von GRDB auf Millisekunden rundet.
    static func databaseDateEncodingStrategy(for column: String) -> DatabaseDateEncodingStrategy {
        .timeIntervalSinceReferenceDate
    }

    static func databaseDateDecodingStrategy(for column: String) -> DatabaseDateDecodingStrategy {
        .timeIntervalSinceReferenceDate
    }
}
