import Foundation

/// Liest das Transkript eines Programms. Je Programm gibt es eine Umsetzung.
public protocol TranscriptReader: Sendable {
    /// Wirft nur, wenn die Datei selbst nicht lesbar ist. Kaputte Zeilen werden gezählt.
    func read(_ file: URL) throws -> TranscriptResult
}

public struct TranscriptResult: Equatable, Sendable {
    /// Ungefiltert, kann also Zugangsdaten enthalten. Alles daraus, auch `project`, muss durch den
    /// Secret-Filter (#8), bevor es gespeichert, geloggt oder gesendet wird.
    public var session: Session
    /// Zeilen, die kaputt, unbekannt oder zu lang waren.
    public var skippedLines: Int

    public init(session: Session, skippedLines: Int) {
        self.session = session
        self.skippedLines = skippedLines
    }
}

/// Ruft `body` für jede Zeile auf, ohne die Datei ganz zu laden.
/// Eine Zeile über `maxLength` Byte wird verworfen und als `nil` übergeben.
func forEachLine(
    in file: URL, maxLength: Int = 16 << 20, _ body: (Data?) throws -> Void
) throws {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }

    var line = Data()
    var isTooLong = false
    func append(_ part: Data) {
        if isTooLong || line.count + part.count > maxLength {
            isTooLong = true
            line = Data()
        } else {
            line.append(part)
        }
    }
    func finishLine() throws {
        try withPool { try body(isTooLong ? nil : line) }
        line.removeAll(keepingCapacity: true)
        isTooLong = false
    }

    while let chunk = try withPool({ try handle.read(upToCount: 1 << 16) }), !chunk.isEmpty {
        var rest = chunk
        while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
            append(rest[..<end])
            try finishLine()
            rest = rest[(end + 1)...]
        }
        append(rest)
    }
    if isTooLong || !line.isEmpty { try finishLine() }
}

/// Foundation gibt Zwischenobjekte unter macOS sonst erst am Ende der Datei frei.
private func withPool<T>(_ body: () throws -> T) rethrows -> T {
    #if canImport(ObjectiveC)
        try autoreleasepool(invoking: body)
    #else
        try body()
    #endif
}
