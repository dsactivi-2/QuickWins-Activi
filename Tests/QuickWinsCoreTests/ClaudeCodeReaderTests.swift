import Foundation
import Testing

@testable import QuickWinsCore

/// Eigener Ordner je Test, wird am Ende gelöscht.
private func withFolder<T>(_ body: (URL) throws -> T) throws -> T {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    return try body(folder)
}

private func read(_ text: String) throws -> TranscriptResult {
    try withFolder { folder in
        let file = folder.appending(path: "sitzung.jsonl")
        try Data(text.utf8).write(to: file)
        return try ClaudeCodeReader().read(file)
    }
}

private func userLine(_ text: String, cwd: String = "/w/demo") -> String {
    #"{"type":"user","cwd":"\#(cwd)","sessionId":"s1","timestamp":"2026-01-02T03:04:05.000Z","#
        + #""message":{"role":"user","content":"\#(text)"}}"#
}

/// Text der einzigen Nutzernachricht oder `nil`, wenn nichts übrig bleibt.
private func userText(_ text: String) throws -> String? {
    let json = String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
    return try read(userLine(String(json.dropFirst().dropLast()))).session.messages.first?.text
}

private func project(cwd: String) throws -> String {
    try read(userLine("Hallo", cwd: cwd)).session.project
}

@Test func nurNachrichtenVonNutzerUndAssistent() throws {
    let file = try #require(
        Bundle.module.url(forResource: "Fixtures/claude-code", withExtension: "jsonl"))
    let result = try ClaudeCodeReader().read(file)

    #expect(
        result.session.messages == [
            .init(role: .user, text: "Baue die Vorhersage für morgen ein."),
            .init(role: .assistant, text: "Ich sehe mir den Code an."),
            .init(role: .user, text: "Bitte auch den Wind anzeigen."),
            .init(role: .user, text: "So soll es aussehen."),
            .init(role: .user, text: "/pruefen nur die Einheiten"),
            .init(role: .assistant, text: "Vorhersage und Wind sind drin, alle Tests grün."),
        ])
    #expect(result.session.source == .claudeCode)
    #expect(result.session.id == "11111111-2222-4333-8444-555555555555")
    // Ein späterer Wechsel in einen Unterordner ändert das Projekt nicht.
    #expect(result.session.project == "wetter-app")
    // Letzte Nachricht der Fixture: 2026-01-02T03:24:00.500Z
    #expect(result.session.endedAt == Date(timeIntervalSince1970: 1_767_324_240.5))
    #expect(result.skippedLines == 0)
}

@Test(arguments: [
    "system-reminder", "system-update", "task-notification", "conversation-checkpoint",
    "local-command-caveat", "local-command-stdout", "local-command-stderr", "bash-input",
    "bash-stdout", "bash-stderr", "background-result", "beispiel-host-image-references",
])
func systembloeckeVerschwindenAmRand(tag: String) throws {
    let block = "<\(tag)>\nintern\n</\(tag)>"
    let nested = "<\(tag) art='x'>a\n\(block)\nb</\(tag)>"
    for system in [block, nested, block + block, "<\(tag)>nennt <\(tag)> im Text</\(tag)>"] {
        #expect(try userText(system) == nil)
        #expect(try userText("\(system)\nFrage") == "Frage")
        #expect(try userText("Frage\n\(system)") == "Frage")
        #expect(try userText("\(system)\nFrage\n\n\(system)\n") == "Frage")
    }
    #expect(try userText("<\(tag)>ohne Ende") == nil)
}

@Test(arguments: [
    // Windows-Zeilenumbruch, in Swift ein einziges Zeichen
    ("Frage\r\n<system-reminder>x</system-reminder>", "Frage"),
    // Das Ende-Tag liegt hinter dem schon entfernten Teil.
    (
        "Frage\n<system-reminder>a\n<bash-input>b</system-reminder></bash-input>",
        "Frage\n<system-reminder>a"
    ),
    // Ein fremdes Ende-Tag schließt den Block nicht.
    ("<system-reminder>a</bash-input>\nb</system-reminder>\nFrage", "Frage"),
])
func systembloeckeInGrenzfaellen(text: String, expected: String) throws {
    #expect(try userText(text) == expected)
}

@Test(arguments: [
    "Was bedeutet <system-reminder>?",
    "Im Text steht <system-reminder>x</system-reminder>",
    "Erst\n<system-reminder>x</system-reminder>\ndann mehr",
    "Offen\n<system-reminder> bleibt",
    "<b>fett</b>",
])
func zitierteTagsBleibenErhalten(text: String) throws {
    #expect(try userText(text) == text)
}

private final class Box<T>: @unchecked Sendable {
    var result: Result<T, any Error>?
}

/// Führt `body` in einem eigenen Thread aus, damit ein Hänger den Testlauf nicht blockiert.
private func withinTenSeconds<T>(_ body: @escaping @Sendable () throws -> T) throws -> T {
    let box = Box<T>()
    let done = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        box.result = Result { try body() }
        done.signal()
    }
    try #require(done.wait(timeout: .now() + 10) == .success, "länger als 10 Sekunden")
    return try #require(box.result).get()
}

private let reminder = "<system-reminder>x</system-reminder>\n"

/// Eingabe und erwarteter Text je Fall.
private let longMessages = [
    "mitten": (
        "Frage\n" + String(repeating: reminder, count: 300) + "danach",
        "Frage\n" + String(repeating: reminder, count: 300) + "danach"
    ),
    "Anfang": (String(repeating: reminder, count: 4_000) + "Frage", "Frage"),
    "Ende": ("Frage\n" + String(repeating: reminder, count: 4_000), "Frage"),
    "verschachtelt": (
        "Frage\n" + String(repeating: "<system-reminder>\n", count: 4_000)
            + String(repeating: "</system-reminder>\n", count: 4_000),
        "Frage"
    ),
    "ohne Ende": (
        "Frage" + String(repeating: "\n<system-reminder>", count: 8_000),
        "Frage" + String(repeating: "\n<system-reminder>", count: 8_000)
    ),
    // Alle Start-Tags teilen sich ein Ende-Tag, dem viele Leerzeilen folgen.
    "gemeinsames Ende": (
        "Frage" + String(repeating: "\n<system-reminder>", count: 60_000) + "</system-reminder>"
            + String(repeating: "\n", count: 60_000) + "danach",
        "Frage" + String(repeating: "\n<system-reminder>", count: 60_000) + "</system-reminder>"
            + String(repeating: "\n", count: 60_000) + "danach"
    ),
]

@Test(.serialized, arguments: longMessages.keys.sorted())
func vieleSystembloeckeBremsenNicht(name: String) throws {
    let (text, expected) = try #require(longMessages[name])
    let start = ContinuousClock.now
    let result = try withinTenSeconds { try userText(text) }
    print("Systemblöcke \(name): \(ContinuousClock.now - start)")
    let isExpected = result == expected  // hält den langen Text aus der Fehlermeldung heraus
    #expect(isExpected)
}

@Test(arguments: ["/..", "/../..", "/w/../..", "demo/Kern"])
func sucheNachGitEndetFuerJedenPfad(cwd: String) throws {
    _ = try withinTenSeconds { try project(cwd: cwd) }
}

@Test func alleTextbloeckeUndNurTextbloecke() throws {
    let content =
        #"[{"type":"text","text":"eins"},{"type":"neu","text":"intern"},"#
        + #"{"type":"text","text":"zwei"}]"#
    for role in ["user", "assistant"] {
        let result = try read(
            #"{"type":"\#(role)","message":{"role":"\#(role)","content":\#(content)}}"#)
        #expect(result.session.messages.map(\.text) == ["eins\nzwei"], "\(role)")
    }
}

@Test(arguments: [
    (#""commandMode":"prompt""#, true),
    (#""commandMode":"prompt","origin":{"kind":"human"}"#, true),
    (#""commandMode":"prompt","origin":{"kind":"peer"}"#, false),
    (#""commandMode":"prompt","isMeta":true"#, false),
    (#""commandMode":"task-notification""#, false),
])
func wartendeNachrichtNurVomNutzer(fields: String, isFromUser: Bool) throws {
    let result = try read(
        #"{"type":"attachment","attachment":{"type":"queued_command","prompt":"Text",\#(fields)}}"#)
    #expect(result.session.messages.count == (isFromUser ? 1 : 0))
    #expect(result.skippedLines == 0)
}

@Test func nutzerzeileAndererHerkunftZaehltNicht() throws {
    let result = try read(
        #"{"type":"user","origin":{"kind":"plugin"},"message":{"role":"user","content":"Text"}}"#)
    #expect(result.session.messages.isEmpty)
    #expect(result.skippedLines == 0)
}

@Test func projektnameAusArbeitsordnerUndWorktree() throws {
    #expect(try project(cwd: "/w/demo") == "demo")
    #expect(try project(cwd: "/w/demo/.claude/worktrees/issue-1") == "demo")
    #expect(try project(cwd: "/w/demo/.claude/worktrees/a/.claude/worktrees/b") == "demo")
    #expect(try project(cwd: "/w/demo/.claude/worktrees/a/Sources/Kern") == "demo")
    #expect(try project(cwd: "/w/demo/Sources") == "Sources")
    #expect(try project(cwd: "") == "")
    #expect(try project(cwd: "/.claude/worktrees/w") == "/")

    // Von Hand angelegte Worktrees verweisen über eine Datei `.git` auf das Repo.
    let links = [
        ("/w/demo/.git/worktrees/x", "demo"),
        ("../demo/.git/worktrees/x", "demo"),
        ("/w/demo.git/worktrees/x", "demo"),
        ("/w/my.app-bare/worktrees/x", "my.app-bare"),
        ("../.git/modules/modul", nil),
    ]
    for (gitdir, repo) in links {
        try withFolder { folder in
            let tree = folder.appending(path: "ordner")
            try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
            try Data("gitdir: \(gitdir)\n".utf8).write(to: tree.appending(path: ".git"))
            #expect(try project(cwd: tree.path) == repo ?? "ordner", "\(gitdir)")
            #expect(try project(cwd: tree.path + "/a/b") == repo ?? "b", "\(gitdir)")
        }
    }
}

@Test func kaputteUndUnbekannteZeilenWerdenGezaehlt() throws {
    let result = try read(
        [
            userLine("eins"),
            "kein JSON",
            #"["Liste"]"#,
            #"{"ohne":"type"}"#,
            #"{"type":"ganz-neu","text":"unbekannt"}"#,
            #"{"type":"user","message":{"role":"user","content":42}}"#,
            "",
            userLine("zwei"),
            #"{"type":"user","message":{"role":"us"#,
        ].joined(separator: "\n"))
    #expect(result.session.messages.map(\.text) == ["eins", "zwei"])
    #expect(result.skippedLines == 6)
}

@Test func letzteZeileOhneUmbruchWirdGelesen() throws {
    let result = try read(userLine("eins") + "\n" + userLine("zwei"))
    #expect(result.session.messages.map(\.text) == ["eins", "zwei"])
    #expect(result.skippedLines == 0)
}

@Test func leereSitzungErgibtSessionOhneNachrichten() throws {
    let empty = try read("")
    #expect(empty.session.messages.isEmpty)
    #expect(empty.session.id == "sitzung")
    #expect(empty.session.project.isEmpty)
    #expect(abs(empty.session.endedAt.timeIntervalSinceNow) < 60)
    #expect(empty.skippedLines == 0)

    let onlyMetadata = try read(#"{"type":"mode","mode":"normal","sessionId":"s1"}"#)
    #expect(onlyMetadata.session.messages.isEmpty)
    #expect(onlyMetadata.session.id == "s1")
}

@Test func fehlendeDateiMeldetFehler() {
    #expect(throws: (any Error).self) {
        try ClaudeCodeReader().read(URL(filePath: "/gibt/es/nicht.jsonl"))
    }
}

/// Höchster Speicherbedarf des Testprozesses in Byte.
private func peakMemory() throws -> Int {
    #if canImport(Darwin)
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return usage.ru_maxrss
    #else
        // `ru_maxrss` erbt unter Linux den Wert des Elternprozesses und taugt deshalb nicht.
        let status = try String(contentsOfFile: "/proc/self/status", encoding: .utf8)
        let line = try #require(status.split(separator: "\n").first { $0.hasPrefix("VmHWM:") })
        return try #require(Int(line.filter(\.isNumber))) * 1024
    #endif
}

/// Eigener Prozess, weil die Spitze für den ganzen Prozess gilt und parallele Tests sonst mitzählen.
@Test func hundertMegabyteWerdenZeilenweiseGelesen() async {
    await #expect(processExitsWith: .success) {
        try withFolder { folder in
            let file = folder.appending(path: "gross.jsonl")
            try Data().write(to: file)
            let handle = try FileHandle(forWritingTo: file)
            let output = String(repeating: "x", count: 100_000)
            let toolLine =
                #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":""#
                + output + #""}]}}"# + "\n"
            let block = Data((userLine("Frage") + "\n" + toolLine).utf8)
            for _ in 0..<1_000 { try handle.write(contentsOf: block) }
            // Eine einzelne Zeile über der Grenze darf den Speicher ebenfalls nicht füllen.
            let part = Data(repeating: UInt8(ascii: "x"), count: 1_000_000)
            for _ in 0..<100 { try handle.write(contentsOf: part) }
            try handle.write(contentsOf: Data(("\n" + userLine("Ende")).utf8))
            try handle.close()

            let before = try peakMemory()
            let result = try ClaudeCodeReader().read(file)
            let growth = (try peakMemory() - before) / 1_000_000

            #expect(result.session.messages.count == 1_001)
            #expect(result.session.messages.last?.text == "Ende")
            #expect(result.skippedLines == 1)
            #expect(growth < 60)
        }
    }
}
