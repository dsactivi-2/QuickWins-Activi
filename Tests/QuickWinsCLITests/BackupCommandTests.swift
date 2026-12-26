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
        #if os(macOS)
            let products = Bundle(for: CommandLineRun.self).bundleURL.deletingLastPathComponent()
        #else
            let products = Bundle.main.bundleURL
        #endif
        let out = folder.appending(path: "stdout.txt")
        let err = folder.appending(path: "stderr.txt")
        for file in [out, err] { try Data().write(to: file) }
        let process = Process()
        process.executableURL = products.appending(path: "quickwins")
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = ["QUICKWINS_DB": diary.path]
        process.standardOutput = try FileHandle(forWritingTo: out)
        process.standardError = try FileHandle(forWritingTo: err)
        try process.run()
        process.waitUntilExit()
        return (
            process.terminationStatus, try String(contentsOf: out, encoding: .utf8),
            try String(contentsOf: err, encoding: .utf8)
        )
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
