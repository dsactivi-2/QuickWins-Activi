import Foundation

/// Bytes einer Sicherung. Hinter den Seiten von SQLite steht eine Prüfsumme über alles davor.
/// SQLite liest nur so viele Seiten, wie im Kopf stehen, und übergeht den Rest.
struct BackupFile {
    /// Nur die Seiten von SQLite, ohne Prüfsumme.
    let database: Data
    /// Festgeschriebene Änderungen einer von Hand kopierten Datei, die noch nicht in ihr stehen.
    let wal: Data?
    let hasChecksum: Bool

    private static let marker = Data("QWINSUM1".utf8)
    /// Kein Vielfaches der kleinsten Seite (512): Mit und ohne Prüfsumme bleibt unterscheidbar.
    private static let trailerSize = 16

    /// Liest und prüft die Bytes. Die Datei selbst öffnet SQLite nie, sie bleibt unverändert.
    /// shortcut: Die Datei liegt ganz im Speicher, bei Tagebüchern über etwa 1 GB blockweise lesen
    init(reading url: URL) throws {
        let path = url.path
        // Nebendateien liegen neben dem Ziel eines Symlinks.
        let file = url.resolvingSymlinksInPath().path
        let before = try Self.state(path, file)
        let content = try readFile(path)
        let wal = try regularFile(file + "-wal").map { _ in try readFile(file + "-wal") }
        guard try Self.state(path, file) == before else {
            throw StoreError.fileAccess(path, reason: "Ein anderes Programm ändert sie gerade.")
        }
        guard !content.isEmpty else { throw StoreError.emptyFile(path) }
        guard content.count >= 100, content.starts(with: Data("SQLite format 3\0".utf8)) else {
            throw StoreError.damaged(path)
        }
        let rawPageSize = Self.integer(content, 16..<18)
        let pageSize = rawPageSize == 1 ? 65_536 : rawPageSize
        guard pageSize >= 512, pageSize & (pageSize - 1) == 0 else {
            throw StoreError.damaged(path)
        }
        // Die Seitenzahl im Kopf gilt nur, wenn die Kennung ihrer Fassung zum Änderungszähler passt.
        let changeCounter = Self.integer(content, 24..<28)
        let versionValidFor = Self.integer(content, 92..<96)
        let declaredPages = Self.integer(content, 28..<32)
        let headerSize =
            changeCounter == versionValidFor && declaredPages > 0
            ? declaredPages * pageSize : nil
        let hasWAL = wal?.isEmpty == false

        let database: Data
        let hasChecksum: Bool
        if let headerSize {
            if content.count == headerSize + Self.trailerSize {
                guard Self.hasValidChecksum(content) else {
                    throw StoreError.checksumMismatch(path)
                }
                database = content.prefix(headerSize)
                hasChecksum = true
            } else if content.count == headerSize {
                database = content
                hasChecksum = false
            } else if hasWAL, content.count % pageSize == 0 {
                // Ein Teilcheckpoint kann schon weitere Seiten schreiben, obwohl der Kopf noch
                // eine ältere Seitenzahl nennt. SQLite prüft den gemeinsamen Stand mit dem WAL.
                database = content
                hasChecksum = false
            } else {
                throw StoreError.checksumMismatch(path)
            }
        } else if Self.hasValidChecksum(content) {
            database = content.dropLast(Self.trailerSize)
            hasChecksum = true
        } else if content.count % pageSize == 0 {
            // Ohne gültige Seitenzahl im Kopf nimmt SQLite die Dateigröße als Maß.
            database = content
            hasChecksum = false
        } else {
            throw StoreError.checksumMismatch(path)
        }
        // Die Prüfsumme deckt nur die Hauptdatei ab. Ein danebenliegendes WAL würde sonst
        // stillschweigend verworfen, obwohl darin festgeschriebene Änderungen stehen können.
        if hasChecksum, hasWAL {
            throw StoreError.checksumMismatch(path)
        }
        self.init(database: database, wal: wal, hasChecksum: hasChecksum)
    }

    private init(database: Data, wal: Data?, hasChecksum: Bool) {
        self.database = database
        self.wal = wal
        self.hasChecksum = hasChecksum
    }

    /// Hängt die Prüfsumme an. Danach darf SQLite nicht mehr in die Datei schreiben.
    static func addChecksum(to path: String) throws {
        let content = try readFile(path)
        if let info = try regularFile(path + "-wal"), info.st_size > 0 {
            throw StoreError.fileAccess(
                path + "-wal", reason: "Darin stehen noch nicht übernommene Änderungen.")
        }
        // Ein zweiter Aufruf darf weder eine zweite Prüfsumme anhängen noch die Datei verändern.
        if Self.hasValidChecksum(content) { return }
        let trailer = trailer(content)
        let descriptor = open(path, O_WRONLY | O_APPEND | O_CLOEXEC)
        guard descriptor >= 0 else { throw posixError(path) }
        try writeAndClose(trailer, descriptor, path: path)
    }

    private static func hasValidChecksum(_ content: Data) -> Bool {
        guard content.count >= trailerSize else { return false }
        return content.suffix(trailerSize) == trailer(content.dropLast(trailerSize))
    }

    private static func integer(_ bytes: Data, _ range: Range<Int>) -> Int {
        bytes[range].reduce(0) { $0 << 8 | Int($1) }
    }

    /// FNV-1a mit 64 Bit. Erkennt jedes einzelne geänderte Byte sicher und andere zufällige
    /// Schäden bis auf etwa 1 zu 2^64. Kein Schutz vor Absicht.
    private static func trailer(_ content: Data) -> Data {
        let hash = content.withUnsafeBytes { bytes in
            bytes.reduce(0xCBF2_9CE4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
        }
        return marker + withUnsafeBytes(of: hash.bigEndian) { Data($0) }
    }

    /// Größe und Zeit der Datei. Solange SQLite in sie schreibt, liegt ein Journal daneben.
    private static func state(_ path: String, _ file: String) throws -> [[Int]] {
        guard try regularFile(path) != nil else {
            throw StoreError.fileAccess(path, reason: "Die Datei gibt es nicht.")
        }
        let journal = file + "-journal"
        if let info = try regularFile(journal), info.st_size > 0,
            try readFile(journal).starts(with: [0xD9, 0xD5, 0x05, 0xF9])
        {
            throw StoreError.fileAccess(
                path,
                reason: "Ein Schreibvorgang darin ist nicht abgeschlossen (\(journal)). "
                    + "Bitte eine andere Sicherung nehmen.")
        }
        return try [file, file + "-wal"].map {
            guard let info = try regularFile($0) else { return [] }
            #if canImport(Darwin)
                let time = info.st_mtimespec
            #else
                let time = info.st_mtim
            #endif
            return [Int(info.st_size), Int(time.tv_sec), Int(time.tv_nsec)]
        }
    }
}
