import Foundation
import QuickWinsCore
import Testing

/// Startet das gebaute `quickwins mcp` mit eigenem Tagebuch und spricht das Protokoll wie ein Programm.
private final class RunningServer {
    let folder = FileManager.default.temporaryDirectory.appending(path: "quickwins-mcp-\(UUID())")
    var diary: URL { folder.appending(path: "tagebuch.sqlite") }
    var log: URL { folder.appending(path: "stderr.txt") }
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var received = Data()
    private var lastID = 0

    init(source: String? = "codex", initialize: Bool = true) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: log.path, contents: nil)
        process.executableURL = Self.products.appending(path: "quickwins")
        process.arguments = ["mcp"] + (source.map { ["--source", $0] } ?? [])
        process.environment = ["QUICKWINS_DB": diary.path, "TZ": "Europe/Berlin"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = try FileHandle(forWritingTo: log)
        try process.run()
        // Der Test hält selbst kein Schreibende offen, sonst käme das Ende der Ausgabe nie an.
        try output.fileHandleForWriting.close()
        // Beendet einen hängenden Server. Lesen und Warten enden damit auch, der Test schlägt fehl.
        DispatchQueue.global().asyncAfter(deadline: .now() + 60) { [process] in
            if process.isRunning { process.terminate() }
        }
        guard initialize else { return }
        let answer = try request(
            "initialize",
            [
                "protocolVersion": "2025-11-25", "capabilities": [String: Any](),
                "clientInfo": ["name": "test", "version": "1"],
            ])
        let result = try #require(answer["result"] as? [String: Any])
        #expect((result["serverInfo"] as? [String: Any])?["name"] as? String == "quickwins")
        try send(["jsonrpc": "2.0", "method": "notifications/initialized"])
    }

    deinit {
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Ordner mit den gebauten Programmen, unter macOS liegt dort auch das Testbündel.
    private static var products: URL {
        #if os(macOS)
            Bundle(for: RunningServer.self).bundleURL.deletingLastPathComponent()
        #else
            Bundle.main.bundleURL
        #endif
    }

    func write(_ line: String) throws {
        try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
    }

    func send(_ message: [String: Any]) throws {
        try write(String(decoding: JSONSerialization.data(withJSONObject: message), as: UTF8.self))
    }

    /// Nächste Zeile von stdout. Alles, was kein JSON-RPC ist, lässt den Test scheitern.
    func readMessage() throws -> [String: Any]? {
        while true {
            if let end = received.firstIndex(of: UInt8(ascii: "\n")) {
                let line = Data(received[..<end])
                received = Data(received[(end + 1)...])
                let message = try #require(
                    try JSONSerialization.jsonObject(with: line) as? [String: Any])
                #expect(message["jsonrpc"] as? String == "2.0")
                return message
            }
            let data = output.fileHandleForReading.availableData
            if data.isEmpty {
                #expect(received.isEmpty)
                return nil
            }
            received.append(data)
        }
    }

    func request(_ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] {
        lastID += 1
        try send(["jsonrpc": "2.0", "id": lastID, "method": method, "params": params])
        let answer = try #require(try readMessage())
        #expect(answer["id"] as? Int == lastID)
        return answer
    }

    func call(_ tool: String, _ arguments: [String: Any]) throws -> (text: String, failed: Bool) {
        let answer = try request("tools/call", ["name": tool, "arguments": arguments])
        let result = try #require(answer["result"] as? [String: Any])
        let content = try #require(result["content"] as? [[String: Any]])
        return (try #require(content.first?["text"] as? String), result["isError"] as? Bool == true)
    }

    /// Aufruf, der gelingen muss.
    func json(_ tool: String, _ arguments: [String: Any]) throws -> [String: Any] {
        let (text, failed) = try call(tool, arguments)
        #expect(!failed, "\(text)")
        return try #require(
            try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func summaries(_ tool: String, _ arguments: [String: Any]) throws -> (
        entries: [String], cursor: String?
    ) {
        let page = try json(tool, arguments)
        let entries = try #require(page["entries"] as? [[String: Any]])
        return (entries.compactMap { $0["summary"] as? String }, page["next_cursor"] as? String)
    }

    func closeInput() throws { try input.fileHandleForWriting.close() }

    /// Schließt die Eingabe und wartet auf das Ende.
    func finish() throws -> Int32 {
        try closeInput()
        #expect(try readMessage() == nil)
        process.waitUntilExit()
        #expect(process.terminationReason == .exit)
        return process.terminationStatus
    }

    func logText() throws -> String { try String(contentsOf: log, encoding: .utf8) }
}

// Künstlich und zusammengesetzt, damit kein Scanner anschlägt.
private let token = "ghp_" + String(repeating: "a1B2", count: 9)

@Test func jedesToolAntwortetUndDerServerEndetSauber() throws {
    let server = try RunningServer()
    let added = try server.json(
        "diary_add", ["summary": " Größe 🎉 ", "open_items": "Rest", "project": "demo"])
    #expect(added["summary"] as? String == "Größe 🎉")
    #expect(added["open_items"] as? String == "Rest")
    #expect(added["project"] as? String == "demo")
    #expect(added["source"] as? String == "codex")

    for (tool, arguments) in [("diary_list", [:]), ("diary_search", ["query": "gröSSE"])] {
        let page = try server.json(tool, arguments)
        #expect(page["next_cursor"] == nil)
        let entries = try #require(page["entries"] as? [[String: Any]])
        if tool == "diary_list" {
            #expect(entries.first?["id"] as? String == added["id"] as? String)
        }
    }
    #expect(try server.summaries("diary_search", ["query": "GRÖßE"]).entries == ["Größe 🎉"])
    #expect(try server.summaries("diary_search", ["query": "fehlt"]).entries == [])

    #expect(try server.finish() == 0)
    #expect(try server.logText() == "")
}

@Test func lesendeToolsSindGekennzeichnetUndLoeschenGibtEsNicht() throws {
    let result = try #require(try RunningServer().request("tools/list")["result"] as? [String: Any])
    let tools = try #require(result["tools"] as? [[String: Any]])
    var readOnly: [String: Bool] = [:]
    for tool in tools {
        let annotations = try #require(tool["annotations"] as? [String: Any])
        readOnly[try #require(tool["name"] as? String)] = annotations["readOnlyHint"] as? Bool
    }
    #expect(readOnly == ["diary_add": false, "diary_list": true, "diary_search": true])
}

@Test func geheimnisseStehenNirgends() throws {
    let server = try RunningServer()
    let (text, failed) = try server.call(
        "diary_add",
        ["summary": "a \(token)", "open_items": "password=\(token)", "project": "p \(token)"])
    #expect(!failed)
    #expect(text.components(separatedBy: "[ENTFERNT]").count == 4)
    var answers = [text]
    // Auch abgelehnte Eingaben tauchen in keinem Fehlertext auf.
    for arguments: [String: Any] in [
        ["summary": "x", token: "x"], ["summary": ["a": token]],
        ["summary": "data:text/plain,\(token)"], ["summary": "x", "project": "a\n\(token)"],
        ["summary": String(repeating: token, count: 200)],
    ] {
        let answer = try server.call("diary_add", arguments)
        #expect(answer.failed)
        answers.append(answer.text)
    }
    for field in ["source", "cursor", "from", "limit"] {
        let answer = try server.call("diary_list", [field: token])
        #expect(answer.failed)
        answers.append(answer.text)
    }
    answers.append(try server.call(token, [:]).text)
    #expect(try server.summaries("diary_list", [:]).entries.count == 1)
    #expect(try server.finish() == 0)

    #expect(!answers.joined().contains(token))
    #expect(!(try server.logText().contains(token)))
    for file in try FileManager.default.contentsOfDirectory(
        at: server.folder, includingPropertiesForKeys: nil)
    {
        #expect(try Data(contentsOf: file).range(of: Data(token.utf8)) == nil)
    }
}

@Test func agentSchreibtNurNeuesUnterDerEingerichtetenQuelle() throws {
    let server = try RunningServer(source: "pi")
    let store = try Store(url: server.diary)
    let byHand = try store.update(
        store.upsert(Entry(source: .pi, sessionID: "s", project: "demo", summary: "von Hand")))
    for field in ["source", "sessionID", "session_id", "id", "isEditedByHand"] {
        let answer = try server.call("diary_add", ["summary": "x", field: byHand.id.uuidString])
        #expect(answer.failed)
        #expect(answer.text.contains("open_items, project, summary"))
    }
    for _ in 1...2 { _ = try server.json("diary_add", ["summary": "gleich"]) }

    #expect(try store.get(byHand.id) == byHand)
    let added = try store.list().filter { $0.id != byHand.id }
    #expect(added.map(\.summary) == ["gleich", "gleich"])
    #expect(added.allSatisfy { $0.source == .pi && $0.sessionID == nil && !$0.isEditedByHand })
}

@Test func ohneQuelleIstNurLesenMoeglich() throws {
    let server = try RunningServer(source: nil)
    let answer = try server.call("diary_add", ["summary": "x"])
    #expect(answer.failed)
    #expect(answer.text.contains("--source"))
    #expect(try server.summaries("diary_list", [:]).entries == [])
}

@Test(arguments: ["manual", "unbekannt"])
func falscheQuelleStartetDenServerNicht(source: String) throws {
    let server = try RunningServer(source: source, initialize: false)
    #expect(try server.finish() != 0)
    #expect(try server.logText().contains("claude-code, codex"))
}

@Test func blaetternVertraegtNeueEintraege() throws {
    let server = try RunningServer()
    let store = try Store(url: server.diary)
    for number in 1...7 {
        try store.upsert(
            Entry(
                createdAt: Date(timeIntervalSince1970: 1_000 + Double(number / 3) / 7),
                source: .hermes, project: "demo", summary: "alt \(number)"))
    }
    for (tool, query) in [("diary_list", [:]), ("diary_search", ["query": "ALT"])] {
        var seen: [String] = []
        var cursor: String?
        repeat {
            var arguments: [String: Any] = query
            arguments["limit"] = 2
            arguments["project"] = "demo"
            arguments["cursor"] = cursor
            let page = try server.summaries(tool, arguments)
            #expect(page.entries.count <= 2)
            seen += page.entries
            cursor = page.cursor
            _ = try server.json(
                "diary_add", ["summary": "alt neu \(tool) \(seen.count)", "project": "demo"])
        } while cursor != nil && seen.count < 40
        #expect(Set(seen).count == seen.count)
        #expect(seen.filter { !$0.contains("neu") }.sorted() == (1...7).map { "alt \($0)" })
    }
}

@Test func filterNachTagUndQuelle() throws {
    let server = try RunningServer()
    let store = try Store(url: server.diary)
    // 23:30 Uhr UTC am 23. ist in Berlin schon der 24.
    for (time, source) in [("2026-12-23T12:00:00Z", Source.pi), ("2026-12-23T23:30:00Z", .codex)] {
        try store.upsert(
            Entry(
                createdAt: Date(time, strategy: .iso8601), source: source, project: "",
                summary: time))
    }
    func found(_ arguments: [String: Any]) throws -> [String] {
        try server.summaries("diary_list", arguments).entries
    }
    #expect(try found(["from": "2026-12-24", "to": "2026-12-24"]) == ["2026-12-23T23:30:00Z"])
    #expect(try found(["to": "2026-12-23"]) == ["2026-12-23T12:00:00Z"])
    #expect(try found(["from": "2026-12-25"]) == [])
    #expect(try found(["source": "pi", "project": "", "cursor": NSNull()]).count == 1)
    let page = try server.json("diary_list", ["limit": 1])
    let entries = try #require(page["entries"] as? [[String: Any]])
    #expect(entries.first?["created_at"] as? String == "2026-12-24T00:30:00+01:00")
}

@Test func falscheEingabenErklaerenSichUndDerServerLaeuftWeiter() throws {
    let server = try RunningServer()
    let long = String(repeating: "x", count: 4_001)
    // Ein einziges sichtbares Zeichen, aber tausende Codepunkte.
    let stacked = "e" + String(repeating: "\u{301}", count: 4_000)
    let cases: [(String, [String: Any], String)] = [
        ("diary_add", [:], "summary fehlt"),
        ("diary_add", ["summary": " \n "], "summary fehlt"),
        ("diary_add", ["summary": 7], "summary muss Text"),
        ("diary_add", ["summary": long], "höchstens 4000"),
        ("diary_add", ["summary": stacked], "höchstens 4000"),
        ("diary_add", ["summary": "a\0b"], "Nullzeichen"),
        ("diary_add", ["summary": "x", "open_items": long], "open_items ist zu lang"),
        ("diary_add", ["summary": "x", "project": String(repeating: "x", count: 201)], "200"),
        ("diary_add", ["summary": "x", "project": "a\nb"], "eine Zeile"),
        ("diary_list", ["limit": 0], "1 bis 50"),
        ("diary_list", ["limit": 51], "1 bis 50"),
        ("diary_list", ["limit": "5"], "1 bis 50"),
        ("diary_list", ["source": "x"], "claude-code"),
        ("diary_list", ["from": "2026-02-31"], "JJJJ-MM-TT"),
        ("diary_list", ["to": "gestern"], "JJJJ-MM-TT"),
        ("diary_list", ["from": "2026-02-02", "to": "2026-02-01"], "from liegt nach to"),
        ("diary_list", ["cursor": "nan_\(UUID())"], "next_cursor"),
        ("diary_list", ["query": "x"], "Unbekannte Angabe"),
        ("diary_search", [:], "query fehlt"),
        ("diary_delete", ["id": "1"], "diary_add"),
    ]
    for (tool, arguments, expected) in cases {
        let answer = try server.call(tool, arguments)
        #expect(answer.failed, "\(tool) \(expected)")
        #expect(answer.text.contains(expected), "\(answer.text)")
    }
    for line in ["{", "kein JSON", "[]", "{\"jsonrpc\":\"2.0\",\"id\":1}", "\u{0}"] {
        try server.write(line)
        #expect(try server.readMessage()?["error"] != nil, "\(line)")
    }
    #expect(try server.request("gibt/es/nicht")["error"] != nil)
    #expect(try server.request("tools/call", ["arguments": 5])["error"] != nil)
    #expect(try server.summaries("diary_list", [:]).entries == [])
    #expect(try server.finish() == 0)
}

@Test func unlesbaresTagebuchBeendetDenServerNicht() throws {
    let server = try RunningServer()
    try Data(repeating: 65, count: 5_000).write(to: server.diary)
    let answer = try server.call("diary_add", ["summary": "Inhalt"])
    #expect(answer.failed)
    #expect(answer.text.contains("Tagebuch"))
    #expect(try server.logText().contains("quickwins mcp: diary_add"))
    #expect(!(try server.logText().contains("Inhalt")))
    try FileManager.default.removeItem(at: server.diary)
    _ = try server.json("diary_add", ["summary": "geht wieder"])
    #expect(try server.finish() == 0)
}

@Test func endeDerEingabeWartetAufLaufendeAnfragen() throws {
    let server = try RunningServer()
    for number in 1...20 {
        try server.send([
            "jsonrpc": "2.0", "id": "n\(number)", "method": "tools/call",
            "params": ["name": "diary_add", "arguments": ["summary": "\(number)"]],
        ])
    }
    try server.closeInput()
    var answered = 0
    while try server.readMessage() != nil { answered += 1 }
    #expect(answered == 20)
    #expect(try Store(url: server.diary).list().count == 20)
}
