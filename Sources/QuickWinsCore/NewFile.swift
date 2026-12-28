import Foundation

/// Schreibt eine neue Datei, die nur der eigene Benutzer lesen darf.
func writeNew(_ data: Data, to path: String) throws {
    let descriptor = try createNew(path)
    do {
        try writeAndClose(data, descriptor, path: path)
    } catch {
        unlink(path)
        throw error
    }
}

/// O_EXCL überschreibt nichts und folgt keinem Symlink, auch keinem ohne Ziel.
func createNew(_ path: String) throws -> Int32 {
    let descriptor = open(path, O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw posixError(path) }
    return descriptor
}

/// Nicht über `FileHandle`, weil dessen Fehler die Ursache nicht auf Deutsch nennen.
func writeAndClose(_ data: Data, _ descriptor: Int32, path: String) throws {
    defer { close(descriptor) }
    try data.withUnsafeBytes { bytes in
        var written = 0
        while written < bytes.count {
            let count = write(
                descriptor, bytes.baseAddress! + written, bytes.count - written)
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { throw posixError(path) }
            written += count
        }
    }
    guard fsync(descriptor) == 0 else { throw posixError(path) }
}

func readFile(_ path: String) throws -> Data {
    do {
        return try Data(contentsOf: URL(filePath: path))
    } catch {
        let reason =
            access(path, R_OK) == 0
            ? error.localizedDescription : "Dafür fehlt die Berechtigung."
        throw StoreError.fileAccess(path, reason: reason)
    }
}

/// `nil`, wenn es die Datei nicht gibt. Eine Pipe würde beim Öffnen für immer warten.
func regularFile(_ path: String) throws -> stat? {
    var info = stat()
    guard stat(path, &info) == 0 else {
        if errno == ENOENT { return nil }
        throw posixError(path)
    }
    switch info.st_mode & S_IFMT {
    case S_IFREG: return info
    case S_IFDIR: throw StoreError.fileAccess(path, reason: "Das ist ein Ordner.")
    default: throw StoreError.fileAccess(path, reason: "Das ist keine normale Datei.")
    }
}

func syncFolder(_ path: String) throws {
    let descriptor = open(path, O_RDONLY)
    guard descriptor >= 0 else { throw posixError(path) }
    defer { close(descriptor) }
    guard fsync(descriptor) == 0 else { throw posixError(path) }
}

func posixError(_ path: String) -> StoreError {
    switch errno {
    case EEXIST: .fileExists(path)
    case ENOENT, ENOTDIR: .fileAccess(path, reason: "Den Ordner gibt es nicht.")
    case EACCES, EPERM: .fileAccess(path, reason: "Dafür fehlt die Berechtigung.")
    case EROFS: .fileAccess(path, reason: "Der Datenträger ist schreibgeschützt.")
    case ENOSPC, EDQUOT: .fileAccess(path, reason: "Der Speicherplatz ist voll.")
    case let code: .fileAccess(path, reason: String(cString: strerror(code)))
    }
}
