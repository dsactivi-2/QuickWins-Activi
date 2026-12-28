import Foundation
import GRDB

extension Store {
    public struct Restored: Sendable {
        /// Kopie des bisherigen Tagebuchs, `nil`, wenn es dort noch keine Einträge gab.
        public var previous: URL?
        /// `false` bei einer von Hand kopierten Datei: Schäden im Text sind dann nicht erkennbar.
        public var hasChecksum: Bool
    }

    /// Nebendateien von SQLite, die Hauptdatei zuletzt.
    private static let suffixes = ["-shm", "-wal", "-journal", ""]

    /// Öffnet ein vorhandenes Tagebuch, ohne ein neues anzulegen.
    public init(existing url: URL) throws {
        guard try regularFile(url.path) != nil else { throw StoreError.noDiary(url.path) }
        try Self.requireWritable(url.path)
        self = try explainingErrors(url.path) { try Store(url: url) }
    }

    /// Schreibt eine geprüfte Kopie mit Prüfsumme in eine neue Datei. Andere Programme dürfen
    /// dabei weiterarbeiten.
    public func backup(to url: URL) throws {
        try database.read { try Self.copy($0, from: database.path, to: url.path) }
        do {
            // Eine beschädigte Kopie soll niemand für eine Sicherung halten.
            _ = try explainingErrors(database.path) {
                try DatabaseQueue(path: url.path).read {
                    try Self.verify($0, path: database.path)
                }
            }
            try BackupFile.addChecksum(to: url.path)
        } catch {
            unlink(url.path)
            throw error
        }
    }

    /// Ersetzt das Tagebuch durch die Sicherung. Vorher wird die Sicherung geprüft und das
    /// vorhandene Tagebuch daneben gesichert. Scheitert ein Schritt, bleibt das Tagebuch erhalten.
    ///
    /// Andere Programme dürfen das Tagebuch offen haben. Im eigenen Prozess darf gerade keine
    /// Verbindung darauf zugreifen: Hier wird die Datei auch ohne SQLite geöffnet, und ihr
    /// Schließen löst dessen Sperren im ganzen Prozess.
    /// - Parameter timeout: so viele Sekunden wartet es auf andere Programme
    public static func restore(
        from backup: URL, to diary: URL, timeout: TimeInterval = 30
    ) throws -> Restored {
        guard let source = try regularFile(backup.path) else {
            throw StoreError.fileAccess(backup.path, reason: "Die Datei gibt es nicht.")
        }
        // Ein Symlink bleibt stehen, ersetzt wird sein Ziel.
        let file = diary.resolvingSymlinksInPath()
        for suffix in suffixes { _ = try regularFile(file.path + suffix) }
        if let target = try regularFile(file.path) {
            // Erkennt auch Symlinks und Hardlinks.
            guard target.st_dev != source.st_dev || target.st_ino != source.st_ino else {
                throw StoreError.sameFile(backup.path)
            }
            try requireWritable(file.path)
        }
        let content = try BackupFile(reading: backup)

        // Alles Weitere arbeitet mit einer eigenen Kopie der geprüften Bytes im selben Ordner.
        let folder = file.deletingLastPathComponent().path
        do {
            try FileManager.default.createDirectory(
                atPath: folder, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            throw StoreError.fileAccess(folder, reason: "Der Ordner lässt sich nicht anlegen.")
        }
        let staged = temporaryPath(in: folder)
        defer { removeAll(staged) }
        try explainingErrors(folder) {
            try writeNew(content.database, to: staged)
            if let wal = content.wal { try writeNew(wal, to: staged + "-wal") }
        }
        let new = try explainingErrors(folder, damaged: backup.path) {
            let new = try DatabaseQueue(path: staged)
            try new.writeWithoutTransaction { db in
                // Aus einer Sicherung im WAL-Modus soll kein Tagebuch im WAL-Modus werden.
                try db.execute(sql: "PRAGMA journal_mode = DELETE")
                _ = try verify(db, path: backup.path)
            }
            return new
        }
        let previous = try explainingErrors(file.path) {
            try replace(file, diary: diary, with: new, timeout: timeout)
        }
        return Restored(previous: previous, hasChecksum: content.hasChecksum)
    }

    static func replace(
        _ file: URL, diary: URL, with new: DatabaseQueue, timeout: TimeInterval,
        install: (DatabaseQueue, Database) throws -> Void = { new, db in
            try new.read { try $0.backup(to: db) }
        }
    ) throws -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let name = file.deletingPathExtension().lastPathComponent
        let previous = file.deletingLastPathComponent().appending(
            path: "\(name)-vor-restore-\(formatter.string(from: Date()))"
                + "-\(UUID().uuidString.prefix(8)).sqlite")

        let current: DatabaseQueue
        do {
            switch try contentState(file.path) {
            // Ein Symlink ohne Ziel fällt hier auf.
            case .none: _ = try Store(url: diary)
            // Gar nicht erst öffnen: SQLite könnte dabei Nebendateien löschen, bevor sie
            // gesichert sind.
            case .unusable: throw DatabaseError(resultCode: .SQLITE_NOTADB)
            case .database: break
            }
            var configuration = Configuration()
            configuration.busyMode = .timeout(timeout)
            // Nicht über `Store`: In einer beschädigten Datei, die leer aussieht, legte er Neues an.
            let opened = try DatabaseQueue(path: file.path, configuration: configuration)
            try opened.writeWithoutTransaction { db in
                // Hält die Sperre bis zum Schließen. Sonst ginge verloren, was ein anderes Programm
                // zwischen dem Sichern und dem Ersetzen schreibt.
                // Der Modus erst mit der Sperre: Sonst behielte SQLite beim Warten die Lesesperre
                // und blockierte den, auf den es wartet. Bei WAL greift er erst beim zweiten BEGIN.
                try db.execute(
                    sql: """
                        BEGIN EXCLUSIVE; PRAGMA locking_mode = EXCLUSIVE; COMMIT;
                        BEGIN EXCLUSIVE; COMMIT
                        """)
            }
            current = opened
        } catch let error as DatabaseError where error.isDamage {
            // SQLite kann das Tagebuch nicht öffnen, also auch nicht überschreiben.
            let copies = try copyBytes(file.path, to: previous.path)
            try withExtendedLifetime(copies) {
                try new.close()
                // Erst die alten Nebendateien weg, sonst spielt SQLite sie in die neue Datei ein.
                for suffix in suffixes.dropLast() {
                    guard unlink(file.path + suffix) == 0 || errno == ENOENT else {
                        throw posixError(file.path + suffix)
                    }
                }
                guard rename(new.path, file.path) == 0 else { throw posixError(file.path) }
                try syncFolder(file.deletingLastPathComponent().path)
            }
            return previous
        }
        // Fehler beim Einspielen gehören nicht mehr in den Schaden-Zweig: Die Kopie des
        // bisherigen Tagebuchs ist bereits fertig und darf nicht überschrieben werden.
        return try overwrite(current, file.path, with: new, previous: previous, install: install)
    }

    /// Schreibt in die vorhandene Datei, in einer Transaktion: Nach einem Abbruch stellt SQLite den
    /// alten Stand her, und offene Programme sehen den neuen.
    /// - Returns: `previous`, wenn eine Kopie nötig war
    private static func overwrite(
        _ current: DatabaseQueue, _ path: String, with new: DatabaseQueue, previous: URL,
        install: (DatabaseQueue, Database) throws -> Void
    ) throws -> URL? {
        // Schließen löst die Sperren von SQLite in diesem Prozess, deshalb bis zum Ende offen halten.
        var copies: [FileHandle] = []
        defer { withExtendedLifetime(copies) {} }
        return try current.writeWithoutTransaction { db in
            var count: Int?
            do {
                count = try verify(db, path: path)
            } catch let error as StoreError {
                switch error {
                case .newerSchema, .foreignDatabase: throw error
                default: break
                }
            } catch let error as DatabaseError where error.isDamage {}
            try restrictPermissions(path)
            switch count {
            case 0: break
            case nil:
                // Beschädigt: Eine Kopie über SQLite ließe weg, was der Kopf nicht mehr nennt.
                copies = try copyBytes(path, to: previous.path)
            default:
                let folder = previous.deletingLastPathComponent().path
                let temporary = temporaryPath(in: folder)
                defer { removeAll(temporary) }
                try explainingErrors(folder) {
                    try copy(db, from: path, to: temporary)
                    try BackupFile.addChecksum(to: temporary)
                    guard rename(temporary, previous.path) == 0 else { throw posixError(folder) }
                    try syncFolder(folder)
                }
            }
            try install(new, db)
            return count == 0 ? nil : previous
        }
    }

    private enum ContentState { case none, database, unusable }

    private static func contentState(_ path: String) throws -> ContentState {
        guard let info = try regularFile(path), info.st_size > 0 else {
            // Ohne Hauptdatei löscht SQLite Nebendateien, darin kann aber noch etwas stehen.
            let hasRest = try suffixes.contains { try (regularFile(path + $0)?.st_size ?? 0) > 0 }
            return hasRest ? .unusable : .none
        }
        guard let handle = FileHandle(forReadingAtPath: path) else {
            throw StoreError.fileAccess(path, reason: "Dafür fehlt die Berechtigung.")
        }
        defer { try? handle.close() }
        let header = try handle.read(upToCount: 16)
        return header == Data("SQLite format 3\0".utf8) ? .database : .unusable
    }

    /// Kopiert die Bytes samt Nebendateien. Der endgültige Name entsteht erst, wenn alles da ist.
    /// - Returns: die offenen Originale, siehe `overwrite`
    private static func copyBytes(_ path: String, to previous: String) throws -> [FileHandle] {
        let folder = URL(filePath: previous).deletingLastPathComponent().path
        let temporary = temporaryPath(in: folder)
        var handles: [FileHandle] = []
        var renamed: [String] = []
        do {
            let existing = try suffixes.filter { try $0.isEmpty || regularFile(path + $0) != nil }
            for suffix in existing {
                var content = Data()
                // Die Hauptdatei kann fehlen, wenn nur Nebendateien übrig sind.
                if try regularFile(path + suffix) != nil {
                    guard let handle = FileHandle(forReadingAtPath: path + suffix) else {
                        throw StoreError.fileAccess(
                            path + suffix, reason: "Dafür fehlt die Berechtigung.")
                    }
                    handles.append(handle)
                    content = try handle.readToEnd() ?? Data()
                }
                try explainingErrors(folder) { try writeNew(content, to: temporary + suffix) }
            }
            for suffix in existing {
                guard rename(temporary + suffix, previous + suffix) == 0 else {
                    throw posixError(folder)
                }
                renamed.append(previous + suffix)
            }
            try syncFolder(folder)
        } catch {
            removeAll(temporary)
            for path in renamed { unlink(path) }
            throw error
        }
        return handles
    }

    /// Kopiert mit der Online-Sicherung von SQLite in eine neue Datei ohne WAL-Modus.
    private static func copy(_ db: Database, from source: String, to path: String) throws {
        close(try createNew(path))
        do {
            try explainingErrors(path, damaged: source) {
                let new = try DatabaseQueue(path: path)
                try new.writeWithoutTransaction {
                    try db.backup(to: $0)
                    try $0.execute(sql: "PRAGMA journal_mode = DELETE")
                }
                try new.close()
            }
        } catch {
            removeAll(path)
            throw error
        }
    }

    /// Verrät nach einem Abbruch, dass die Datei unfertig ist.
    private static func temporaryPath(in folder: String) -> String {
        "\(folder)/.quickwins-unfertig-\(UUID()).sqlite"
    }

    private static func removeAll(_ path: String) {
        for suffix in suffixes { unlink(path + suffix) }
    }

    private static func requireWritable(_ path: String) throws {
        guard access(path, W_OK) == 0 else {
            throw StoreError.fileAccess(path, reason: "Sie ist schreibgeschützt.")
        }
    }
}

/// Macht aus Fehlern von SQLite einen verständlichen Satz mit dem Namen der betroffenen Datei.
/// `fileAccess` zu einer Zwischendatei nennt `path`, weil niemand deren Namen kennt.
private func explainingErrors<T>(
    _ path: String, damaged: String? = nil, _ work: () throws -> T
) throws -> T {
    do {
        return try work()
    } catch StoreError.fileAccess(let file, let reason) where file.contains("/.quickwins-unfertig-")
    {
        throw StoreError.fileAccess(path, reason: reason)
    } catch let error as DatabaseError {
        if error.isDamage { throw StoreError.damaged(damaged ?? path) }
        let reason =
            switch error.resultCode.primaryResultCode {
            case .SQLITE_BUSY, .SQLITE_LOCKED:
                "Ein anderes Programm benutzt sie gerade. "
                    + "Bitte dort schließen und noch einmal versuchen."
            case .SQLITE_CANTOPEN: "Sie lässt sich nicht öffnen."
            case .SQLITE_FULL: "Der Speicherplatz ist voll."
            default: error.description
            }
        throw StoreError.fileAccess(path, reason: reason)
    }
}

extension DatabaseError {
    fileprivate var isDamage: Bool {
        [.SQLITE_CORRUPT, .SQLITE_NOTADB].contains(resultCode.primaryResultCode)
    }
}
