import Foundation
import GRDB

extension Store {
    /// Öffnet ein vorhandenes Tagebuch, ohne ein neues anzulegen.
    public init(existing url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw StoreError.noDiary(url.path)
        }
        self = try explainingErrors(url.path) { try Store(url: url) }
    }

    /// Schreibt eine geprüfte Kopie in eine neue Datei. Andere Programme dürfen dabei weiterarbeiten.
    public func backup(to url: URL) throws {
        try explainingErrors(database.path) {
            try database.read { try Self.copy($0, to: url) }
            do {
                try DatabaseQueue(path: url.path).read { try Self.verify($0, path: database.path) }
            } catch {
                // Eine beschädigte Kopie soll niemand für eine Sicherung halten.
                try? FileManager.default.removeItem(at: url)
                throw error
            }
        }
    }

    /// Ersetzt das Tagebuch durch die Sicherung. Vorher wird die Sicherung geprüft und das
    /// vorhandene Tagebuch daneben gesichert. Scheitert ein Schritt, bleibt das Tagebuch erhalten.
    /// - Returns: Kopie des bisherigen Tagebuchs, `nil`, wenn es dort noch keine Einträge gab
    public static func restore(from backup: URL, to diary: URL) throws -> URL? {
        guard let backupID = try fileID(backup) else {
            throw StoreError.fileAccess(backup.path, reason: "Die Datei gibt es nicht.")
        }
        guard try backupID != fileID(diary) else { throw StoreError.sameFile(backup.path) }

        return try explainingErrors(backup.path) {
            var configuration = Configuration()
            configuration.readonly = true
            configuration.busyMode = .timeout(30)
            // Eine Lesetransaktion für alles: Was geprüft wurde, wird auch übernommen.
            return try DatabaseQueue(path: backup.path, configuration: configuration).read { db in
                try verify(db, path: backup.path)
                return try explainingErrors(diary.path) { try replace(diary, with: db) }
            }
        }
    }

    private static func replace(_ diary: URL, with backup: Database) throws -> URL? {
        // Ein Symlink bleibt stehen, ersetzt wird sein Ziel.
        let file = diary.resolvingSymlinksInPath()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss-SSS"
        let name = file.deletingPathExtension().lastPathComponent
        let previous = file.deletingLastPathComponent().appending(
            path: "\(name)-vor-restore-\(formatter.string(from: Date())).sqlite")

        let store: Store
        do {
            // Ohne gültigen Dateikopf gar nicht erst öffnen: SQLite könnte dabei Nebendateien
            // löschen, bevor sie gesichert sind.
            guard try hasUsableHeader(file) else { throw DatabaseError(resultCode: .SQLITE_NOTADB) }
            store = try Store(url: diary)
        } catch let error as DatabaseError where error.isDamage {
            try replaceDamaged(file, with: backup, previous: previous)
            return previous
        }
        return try store.database.writeWithoutTransaction { db in
            // Hält die Sperre bis zum Schließen. Sonst ginge verloren, was ein anderes Programm
            // zwischen dem Sichern und dem Ersetzen schreibt.
            try db.execute(sql: "PRAGMA locking_mode = EXCLUSIVE; BEGIN EXCLUSIVE; COMMIT")
            let isEmpty = (try? Int.fetchOne(db, sql: "SELECT COUNT(*) FROM entry")) == 0
            if !isEmpty { try copy(db, to: previous) }
            // Schreibt in die vorhandene Datei, in einer Transaktion: Nach einem Abbruch stellt
            // SQLite den alten Stand her, und offene Programme sehen den neuen.
            try backup.backup(to: db)
            return isEmpty ? nil : previous
        }
    }

    /// Eine fehlende oder leere Datei zählt als brauchbar, daraus macht `Store` ein neues Tagebuch.
    /// Schließen löst die Sperren von SQLite in diesem Prozess, deshalb nur vor dem Öffnen nutzen.
    private static func hasUsableHeader(_ file: URL) throws -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else { return true }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let header = try handle.read(upToCount: 16) ?? Data()
        return header.isEmpty || header == Data("SQLite format 3\0".utf8)
    }

    /// SQLite kann `file` nicht öffnen, also auch nicht sichern oder überschreiben. Deshalb eine
    /// Kopie der Bytes samt Nebendateien und danach ein Austausch der ganzen Datei.
    private static func replaceDamaged(
        _ file: URL, with backup: Database, previous: URL
    ) throws {
        let files = FileManager.default
        let existing = ["", "-journal", "-wal", "-shm"].filter {
            files.fileExists(atPath: file.path + $0)
        }
        let new = file.deletingLastPathComponent().appending(path: ".quickwins-\(UUID()).sqlite")
        var copies: [String] = []
        do {
            for suffix in existing {
                let content = try Data(contentsOf: URL(filePath: file.path + suffix))
                try writeNew(content, to: URL(filePath: previous.path + suffix))
                copies.append(previous.path + suffix)
            }
            try copy(backup, to: new)
        } catch {
            for path in copies { try? files.removeItem(atPath: path) }
            throw error
        }
        // Ab hier ist die Kopie vollständig und bleibt auf jeden Fall liegen.
        do {
            try syncFolder(of: file)
            // Erst die alten Nebendateien weg, sonst spielt SQLite sie in die neue Datei ein.
            for suffix in existing where !suffix.isEmpty {
                try files.removeItem(atPath: file.path + suffix)
            }
            guard rename(new.path, file.path) == 0 else { throw posixError(file.path) }
            try syncFolder(of: file)
        } catch {
            try? files.removeItem(at: new)
            throw error
        }
    }

    /// Kopiert mit der Online-Sicherung von SQLite in eine neue Datei.
    private static func copy(_ db: Database, to url: URL) throws {
        close(try createNew(url))
        do {
            try DatabaseQueue(path: url.path).writeWithoutTransaction { try db.backup(to: $0) }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}

/// Schreibt eine neue Datei, die nur der eigene Benutzer lesen darf.
func writeNew(_ data: Data, to url: URL) throws {
    let file = FileHandle(fileDescriptor: try createNew(url), closeOnDealloc: true)
    do {
        try file.write(contentsOf: data)
        try file.synchronize()
    } catch {
        try? FileManager.default.removeItem(at: url)
        throw error
    }
}

/// O_EXCL überschreibt nichts und folgt keinem Symlink, auch keinem ohne Ziel.
private func createNew(_ url: URL) throws -> Int32 {
    let descriptor = open(url.path, O_CREAT | O_EXCL | O_RDWR, 0o600)
    guard descriptor >= 0 else { throw posixError(url.path) }
    return descriptor
}

private func syncFolder(of url: URL) throws {
    let folder = url.deletingLastPathComponent().path
    let descriptor = open(folder, O_RDONLY)
    guard descriptor >= 0 else { throw posixError(folder) }
    defer { close(descriptor) }
    guard fsync(descriptor) == 0 else { throw posixError(folder) }
}

/// Gerät und Nummer der Datei, erkennt auch Symlinks und Hardlinks. `nil`, wenn es sie nicht gibt.
private func fileID(_ url: URL) throws -> [UInt64]? {
    var info = stat()
    guard stat(url.path, &info) == 0 else {
        if errno == ENOENT { return nil }
        throw posixError(url.path)
    }
    return [UInt64(truncatingIfNeeded: info.st_dev), UInt64(info.st_ino)]
}

private func posixError(_ path: String) -> StoreError {
    switch errno {
    case EEXIST: .fileExists(path)
    case ENOENT, ENOTDIR: .fileAccess(path, reason: "Den Ordner gibt es nicht.")
    case EACCES, EPERM: .fileAccess(path, reason: "Dafür fehlt die Berechtigung.")
    case ENOSPC: .fileAccess(path, reason: "Der Speicherplatz ist voll.")
    case let code: .fileAccess(path, reason: String(cString: strerror(code)))
    }
}

/// Macht aus Fehlern von SQLite einen verständlichen Satz mit dem Namen der betroffenen Datei.
private func explainingErrors<T>(_ path: String, _ work: () throws -> T) throws -> T {
    do {
        return try work()
    } catch let error as DatabaseError {
        if error.isDamage { throw StoreError.damaged(path) }
        let reason =
            switch error.resultCode.primaryResultCode {
            case .SQLITE_BUSY: "Ein anderes Programm benutzt sie gerade."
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
