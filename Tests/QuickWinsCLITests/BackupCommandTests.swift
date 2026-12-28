import Foundation
import QuickWinsCore
import Testing

/// Startet das gebaute `quickwins` mit einem Tagebuch im eigenen Ordner.
private final class CommandLineRun {
    let folder = FileManager.default.temporaryDirectory.appending(path: "quickwins-cli-\(UUID())")
    var diary: URL { folder.appending(path: "tagebuch.sqlite") }

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func callAsFunction(_ arguments: String...) throws -> (code: Int32, out: String, err: String) {
        let out = folder.appending(path: "stdout.txt")
        let err = folder.appending(path: "stderr.txt")
        let process = try start(arguments, out: out, err: err)
        process.waitUntilExit()
        return (
            process.terminationStatus, try String(contentsOf: out, encoding: .utf8),
            try String(contentsOf: err, encoding: .utf8)
        )
    }

    func start(_ arguments: [String], out: URL, err: URL) throws -> Process {
        #if os(macOS)
            let products = Bundle(for: CommandLineRun.self).bundleURL.deletingLastPathComponent()
        #else
            let products = Bundle.main.bundleURL
        #endif
        for file in [out, err] { try Data().write(to: file) }
        let process = Process()
        process.executableURL = products.appending(path: "quickwins")
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = ["QUICKWINS_DB": diary.path]
        process.standardOutput = try FileHandle(forWritingTo: out)
        process.standardError = try FileHandle(forWritingTo: err)
        try process.run()
        return process
    }
}

@Test func sichernExportierenUndWiederherstellen() throws {
    let quickwins = try CommandLineRun()
    let store = try Store(url: quickwins.diary)
    try store.upsert(Entry(source: .manual, project: "demo", summary: "gesichert"))
    let expected = try store.changes(since: 0)

    for arguments in [("backup", "s.sqlite"), ("export", "e.json"), ("export", "e.md")] {
        let result = try quickwins(arguments.0, arguments.1)
        #expect(result.code == 0 && result.err.isEmpty, "\(result)")
        let file = quickwins.folder.appending(path: arguments.1)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
    }
    try store.upsert(Entry(source: .manual, project: "demo", summary: "später"))
    let result = try quickwins("restore", "s.sqlite")
    #expect(result.code == 0)
    #expect(result.out.contains("tagebuch-vor-restore-"))
    #expect(try store.changes(since: 0) == expected)
}

/// Fehlte die Sperre zwischen Sichern und Ersetzen, stünden Einträge in keiner Datei mehr.
@Test func wiederherstellenVerliertNichtsVonAnderenProgrammen() async throws {
    let quickwins = try CommandLineRun()
    let store = try Store(url: quickwins.diary)
    // Größere Einträge verlängern das Sichern und damit die Zeit, in der ein Fehler auffällt.
    for _ in 0..<200 {
        try store.upsert(
            Entry(source: .manual, project: "demo", summary: String(repeating: "Text ", count: 800))
        )
    }
    try store.backup(to: quickwins.folder.appending(path: "s.sqlite"))
    let diary = quickwins.diary
    let writers = (0..<2).map { _ in Task.detached { try await writeUntilCancelled(diary) } }
    // Bei wenigen Kernen beginnen die Schreiber erst, wenn der Test wartet.
    for _ in 0..<3_000 {
        if try store.list().count > 200 { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    for _ in 0..<10 {
        let result = try quickwins("restore", "s.sqlite")
        #expect(result.code == 0, "\(result.err)")
    }
    for writer in writers { writer.cancel() }
    var written: Set<String> = []
    for writer in writers { written.formUnion(try await writer.value) }
    #expect(!written.isEmpty)

    let names = try FileManager.default.contentsOfDirectory(atPath: quickwins.folder.path)
        .filter { $0.hasPrefix("tagebuch") }
    #expect(names.count == 11)
    for name in names {
        let copy = try Store(url: quickwins.folder.appending(path: name))
        written.subtract(try copy.list().map(\.summary))
    }
    #expect(written.isEmpty, "\(written.count) Einträge verloren")
}

private func writeUntilCancelled(_ diary: URL) async throws -> [String] {
    let store = try Store(url: diary)
    var written: [String] = []
    while !Task.isCancelled {
        let text = UUID().uuidString
        try store.upsert(Entry(source: .manual, project: "demo", summary: text))
        written.append(text)
        // Ohne Pause kommt restore bei zwei Schreibern kaum an die Reihe.
        try? await Task.sleep(for: .milliseconds(5))
    }
    return written
}

@Test func abgebrochenesWiederherstellenLaesstKeineHalbeKopieLiegen() throws {
    let quickwins = try CommandLineRun()
    let folder = quickwins.folder
    let store = try Store(url: quickwins.diary)
    for _ in 0..<500 {
        try store.upsert(
            Entry(
                source: .manual, project: "demo", summary: String(repeating: "Text ", count: 2_000))
        )
    }
    let expected = try store.changes(since: 0)
    try store.backup(to: folder.appending(path: "s.sqlite"))

    let process = try quickwins.start(
        ["restore", "s.sqlite"], out: folder.appending(path: "o"), err: folder.appending(path: "e"))
    var copy: String?
    var isRunning = true
    while copy == nil, isRunning {
        // Vor dem Nachsehen fragen, sonst fehlt die Kopie, wenn das Programm dazwischen endet.
        isRunning = process.isRunning
        copy = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .first { $0.contains("-vor-restore-") }
    }
    kill(process.processIdentifier, SIGKILL)
    process.waitUntilExit()

    // Sobald es den endgültigen Namen gibt, ist die Kopie vollständig und trägt ihre Prüfsumme.
    let other = folder.appending(path: "anders.sqlite")
    let restored = try Store.restore(
        from: folder.appending(path: try #require(copy)), to: other)
    #expect(restored.hasChecksum)
    #expect(try Store(url: other).changes(since: 0) == expected)
    #expect(try Store(url: quickwins.diary).changes(since: 0) == expected)
}

@Test func ohnePruefsummeWarntDasProgramm() throws {
    let quickwins = try CommandLineRun()
    try Store(url: quickwins.folder.appending(path: "s.sqlite")).upsert(
        Entry(source: .manual, project: "demo", summary: "von Hand kopiert"))
    let result = try quickwins("restore", "s.sqlite")
    #expect(result.code == 0 && result.err.contains("nicht erkennbar"))
}

@Test func fehlerStehenAufStderrMitCodeUngleichNull() throws {
    let quickwins = try CommandLineRun()
    let missing = try quickwins("backup", "s.sqlite")
    #expect(missing.code != 0 && missing.out.isEmpty)
    #expect(missing.err.contains("Es gibt noch kein Tagebuch"))
    #expect(!FileManager.default.fileExists(atPath: quickwins.diary.path))

    try Data("kaputt".utf8).write(to: quickwins.folder.appending(path: "kaputt.sqlite"))
    let damaged = try quickwins("restore", "kaputt.sqlite")
    #expect(damaged.code != 0 && damaged.err.contains("ist beschädigt"))

    let format = try quickwins("export", "e.txt")
    #expect(format.code != 0 && format.err.contains(".json oder .md"))
}

@Test(arguments: ["backup", "restore", "export"])
func hilfeZeigtEinBeispiel(command: String) throws {
    let result = try CommandLineRun()(command, "--help")
    #expect(result.code == 0)
    #expect(result.out.contains("Beispiel: quickwins \(command)"))
}
