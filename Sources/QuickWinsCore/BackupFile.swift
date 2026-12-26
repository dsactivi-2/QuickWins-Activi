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
        let pageSize = Int(content[16]) << 8 | Int(content[17])
        let pages = content[28..<32].reduce(0) { $0 << 8 | Int($1) }
        // 1 steht im Dateiformat für 65.536.
        let size = pages * (pageSize == 1 ? 65_536 : pageSize)

        if content.count == size + Self.trailerSize {
            guard content.suffix(Self.trailerSize) == Self.trailer(content.prefix(size)) else {
                throw StoreError.checksumMismatch(path)
            }
            self.init(database: content.prefix(size), wal: nil, hasChecksum: true)
        } else if content.count == size || wal?.isEmpty == false {
            self.init(database: content, wal: wal, hasChecksum: false)
        } else {
            throw StoreError.checksumMismatch(path)
        }
    }

    private init(database: Data, wal: Data?, hasChecksum: Bool) {
        self.database = database
        self.wal = wal
        self.hasChecksum = hasChecksum
    }

    /// Hängt die Prüfsumme an. Danach darf SQLite nicht mehr in die Datei schreiben.
    static func addChecksum(to path: String) throws {
        let trailer = trailer(try readFile(path))
        let descriptor = open(path, O_WRONLY | O_APPEND)
        guard descriptor >= 0 else { throw posixError(path) }
        try writeAndClose(trailer, descriptor, path: path)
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
