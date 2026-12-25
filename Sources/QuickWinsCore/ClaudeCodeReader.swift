import Foundation

/// Liest `~/.claude/projects/<projekt>/<sitzung>.jsonl`.
///
/// Anthropic nennt das Zeilenformat intern und änderbar. Geprüft am 25.12.2026:
/// - Aufbau an echten Transkripten von Claude Code 2.1.296 bis 2.1.358
/// - Ablage und JSONL: https://code.claude.com/docs/en/sessions#where-transcripts-are-stored
/// - Unteragenten: https://code.claude.com/docs/en/claude-directory#cleaned-up-automatically
/// - Worktrees: https://code.claude.com/docs/en/worktrees
public struct ClaudeCodeReader: TranscriptReader {
    public init() {}

    /// Ohne Angaben im Transkript gelten: Dateiname als `id`, Änderungsdatum als `endedAt`,
    /// leeres `project`.
    public func read(_ file: URL) throws -> TranscriptResult {
        let decoder = JSONDecoder()
        var id: String?
        var folder: String?
        var endedAt: Date?
        var messages: [Session.Message] = []
        var skippedLines = 0

        try forEachLine(in: file) { data in
            if let data, data.allSatisfy({ $0 <= UInt8(ascii: " ") }) { return }
            guard let data, let line = try? decoder.decode(Line.self, from: data) else {
                skippedLines += 1
                return
            }
            id = id ?? line.sessionId
            // Der erste Ordner zählt: Ein `cd` während der Sitzung ändert das Projekt nicht.
            if folder == nil, line.cwd != "" { folder = line.cwd }
            endedAt = line.date ?? endedAt
            if let message = line.message { messages.append(message) }
        }

        let modified = try FileManager.default.attributesOfItem(atPath: file.path)[
            .modificationDate]
        return TranscriptResult(
            session: Session(
                source: .claudeCode,
                id: id ?? file.deletingPathExtension().lastPathComponent,
                project: folder.map {
                    projectName(URL(fileURLWithPath: $0, isDirectory: true))
                } ?? "",
                endedAt: endedAt ?? modified as? Date ?? Date(),
                messages: messages
            ),
            skippedLines: skippedLines
        )
    }
}

/// Name des Arbeitsordners. In einem Git-Worktree zählt immer der Ordner des Hauptrepos.
private func projectName(_ folder: URL) -> String {
    // Von Claude Code angelegt. Der Pfad genügt, denn der Worktree ist oft schon gelöscht.
    if let range = folder.path.range(of: "/.claude/worktrees/") {
        let repo = String(folder.path[..<range.lowerBound])
        // Ein leerer Pfad stünde sonst für den Ordner des laufenden Prozesses.
        return projectName(URL(fileURLWithPath: repo.isEmpty ? "/" : repo, isDirectory: true))
    }
    // Von Hand angelegt: `.git` ist eine Datei mit „gitdir: <repo>/.git/worktrees/<name>“.
    var root = folder
    while !FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path) {
        let parent = root.deletingLastPathComponent()
        // Bei `/` und nach `..` wird der Pfad nicht kürzer, sonst endet die Suche nie.
        guard parent.path.count < root.path.count else { break }
        root = parent
    }
    let marker = "gitdir: "
    if let link = try? String(contentsOf: root.appendingPathComponent(".git"), encoding: .utf8),
        link.hasPrefix(marker)
    {
        let path = link.dropFirst(marker.count).trimmingCharacters(in: .whitespacesAndNewlines)
        let worktrees = URL(fileURLWithPath: path, relativeTo: root).standardizedFileURL
            .deletingLastPathComponent()
        if worktrees.lastPathComponent == "worktrees" {
            let repo = worktrees.deletingLastPathComponent()
            let name = repo.lastPathComponent
            if name.hasPrefix(".") { return repo.deletingLastPathComponent().lastPathComponent }
            return name.hasSuffix(".git") ? String(name.dropLast(4)) : name
        }
    }
    return folder.lastPathComponent
}

/// Bekannte Zeilen ohne Gesprächstext. Jeder andere Typ zählt als übersprungen.
private let metadataTypes: Set<String> = [
    "agent-name", "agent-setting", "ai-title", "api-request", "api-request-blob",
    "api-request-route", "api-request-shape", "atis-latch", "bridge-session", "call-started",
    "cost-state", "custom-title", "data-flow-incomplete", "data-flow-records", "derived-from",
    "file-history-delta", "file-history-snapshot", "last-prompt", "mode", "permission-mode",
    "pr-link", "queue-operation", "session-owner", "system", "tools-used",
]

private struct Line: Decodable {
    var sessionId: String?
    var cwd: String?
    var date: Date?
    var message: Session.Message?

    private enum Key: String, CodingKey {
        case type, sessionId, cwd, timestamp, message, attachment, origin
        case isMeta, isSidechain, isCompactSummary, isApiErrorMessage
    }

    init(from decoder: any Decoder) throws {
        let line = try decoder.container(keyedBy: Key.self)
        sessionId = try line.decodeIfPresent(String.self, forKey: .sessionId)
        cwd = try line.decodeIfPresent(String.self, forKey: .cwd)

        func isSet(_ key: Key) throws -> Bool {
            try line.decodeIfPresent(Bool.self, forKey: key) ?? false
        }
        // Unteragenten schreiben mit `isSidechain`. Ihr „Nutzer“ ist der Hauptagent.
        let isInternal = try isSet(.isMeta) || isSet(.isSidechain) || isSet(.isCompactSummary)

        let type = try line.decode(String.self, forKey: .type)
        switch type {
        case "user":
            let origin = try line.decodeIfPresent(Origin.self, forKey: .origin)
            let content = try line.decode(Message.self, forKey: .message).content
            if !isInternal, origin.isHuman { message = userMessage(content) }
        case "assistant":
            let reply = try line.decode(Message.self, forKey: .message)
            // Eigene Meldungen von Claude Code, etwa bei API-Fehlern.
            let isSynthetic = try isSet(.isApiErrorMessage) || reply.model == "<synthetic>"
            let text = reply.content.texts.joined(separator: "\n")
            if !isInternal, !isSynthetic, !text.isEmpty {
                message = .init(role: .assistant, text: text)
            }
        case "attachment":
            // Nachrichten, die während der Arbeit eintreffen, stehen nur hier.
            let prompt = try line.decode(Attachment.self, forKey: .attachment).userPrompt
            if !isInternal, let prompt { message = userMessage(prompt) }
        case let type where metadataTypes.contains(type):
            return
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: line, debugDescription: "Unbekannter Zeilentyp")
        }

        if type != "attachment" || message != nil {
            date = try line.decodeIfPresent(String.self, forKey: .timestamp)
                .flatMap { try? Date($0, strategy: .iso8601WithFraction) }
        }
    }
}

extension ParseStrategy where Self == Date.ISO8601FormatStyle {
    fileprivate static var iso8601WithFraction: Self { .init(includingFractionalSeconds: true) }
}

private struct Origin: Decodable {
    var kind: String
}

extension Origin? {
    /// Ohne Angabe stammt die Nachricht vom Nutzer, sonst etwa von `peer` oder `plugin`.
    fileprivate var isHuman: Bool { self == nil || self?.kind == "human" }
}

private struct Message: Decodable {
    var model: String?
    var content: Content
}

/// Inhalt einer Nachricht: ein String oder eine Liste von Blöcken.
private struct Content: Decodable {
    /// Nur Textblöcke, also ohne Gedanken, Bilder, Tool-Aufrufe und Tool-Ergebnisse.
    var texts: [String]

    private struct Block: Decodable {
        var type: String
        var text: String?
    }

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let text = try? value.decode(String.self) {
            texts = [text]
        } else {
            texts = try value.decode([Block].self).filter { $0.type == "text" }.compactMap(\.text)
        }
    }
}

private struct Attachment: Decodable {
    var userPrompt: Content?

    private enum Key: String, CodingKey { case type, commandMode, isMeta, origin, prompt }

    init(from decoder: any Decoder) throws {
        let attachment = try decoder.container(keyedBy: Key.self)
        guard try attachment.decode(String.self, forKey: .type) == "queued_command",
            try attachment.decodeIfPresent(String.self, forKey: .commandMode) == "prompt",
            try attachment.decodeIfPresent(Bool.self, forKey: .isMeta) != true,
            try attachment.decodeIfPresent(Origin.self, forKey: .origin).isHuman
        else { return }
        userPrompt = try attachment.decode(Content.self, forKey: .prompt)
    }
}

/// Blöcke, die Claude Code oder das aufrufende Programm in Nutzernachrichten schreibt.
/// Jeder Eintrag ist ein regulärer Ausdruck. Host-Programme stellen ihren Namen voran.
private let systemTags = [
    "system-reminder", "system-update", "task-notification", "conversation-checkpoint",
    "local-command-caveat", "local-command-stdout", "local-command-stderr",
    "bash-input", "bash-stdout", "bash-stderr", "background-result",
    "[a-z]+-host-image-references",
].joined(separator: "|")

private func userMessage(_ content: Content) -> Session.Message? {
    let text = content.texts.compactMap(userText).joined(separator: "\n")
    return text.isEmpty ? nil : .init(role: .user, text: text)
}

/// Entfernt Systemblöcke am Anfang und am Ende. Im Text zitierte Tags bleiben stehen.
/// Sucht die Tags nur einmal, damit die Zeit auch bei Tausenden Blöcken linear wächst.
private func withoutSystemBlocks(_ raw: String) -> String {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let pattern = try? Regex("</?(\(systemTags))[ >]") else { return text }
    let tags = text.ranges(of: pattern)
    let isEnd = tags.map { text[$0].hasPrefix("</") }
    let ends = blockEnds(tags.map { text[$0].drop { "</".contains($0) }.dropLast() }, isEnd)

    let scalars = text.unicodeScalars
    let spaces = CharacterSet.whitespacesAndNewlines
    var start = text.startIndex
    var stop = text.endIndex
    func endOfBlock(_ tag: Int) -> Int? {
        [ends[tag].matching, ends[tag].first].compactMap(\.self)
            .first { tags[$0].upperBound <= stop }
    }
    func skipSpaces(after tag: Int) -> String.Index {
        scalars[tags[tag].upperBound..<stop].firstIndex { !spaces.contains($0) } ?? stop
    }

    var next = 0
    while next < tags.count, tags[next].lowerBound == start, !isEnd[next] {
        guard let end = endOfBlock(next) else { return "" }
        start = skipSpaces(after: end)
        next = end + 1
    }

    // Von hinten: Folgen auf ein Tag bis `stop` nur Systemblöcke? Je Ende-Tag einmal geprüft.
    var onlyBlocksFrom = Array(repeating: false, count: tags.count + 1)
    var onlyBlocksAfter: [Int: Bool] = [:]
    for tag in tags.indices.dropFirst(next).reversed() where !isEnd[tag] {
        guard tags[tag].upperBound <= stop, let end = endOfBlock(tag) else { continue }
        if onlyBlocksAfter[end] == nil {
            let rest = skipSpaces(after: end)
            onlyBlocksAfter[end] =
                rest == stop
                || (end + 1 < tags.count && tags[end + 1].lowerBound == rest
                    && onlyBlocksFrom[end + 1])
        }
        onlyBlocksFrom[tag] = onlyBlocksAfter[end] == true
        // Der Block muss auf einer eigenen Zeile beginnen, sonst ist er ein Zitat.
        if onlyBlocksFrom[tag], text[text.index(before: tags[tag].lowerBound)].isNewline {
            let last = scalars[start..<tags[tag].lowerBound].lastIndex { !spaces.contains($0) }
            stop = last.map(scalars.index(after:)) ?? start
        }
    }
    return String(text[start..<stop])
}

/// Je Start-Tag das passende Ende-Tag und das erste gleichnamige danach. Das erste gilt, wenn die
/// Zahl der Tags nicht aufgeht, damit kein Nutzertext verloren geht.
private func blockEnds(_ names: [Substring], _ isEnd: [Bool]) -> [(matching: Int?, first: Int?)] {
    var ends: [(matching: Int?, first: Int?)] = Array(repeating: (nil, nil), count: names.count)
    var open: [Substring: [Int]] = [:]
    for (tag, name) in names.enumerated() {
        if !isEnd[tag] {
            open[name, default: []].append(tag)
        } else if let start = open[name]?.popLast() {
            ends[start].matching = tag
        }
    }
    var nextEnd: [Substring: Int] = [:]
    for (tag, name) in names.enumerated().reversed() {
        if isEnd[tag] { nextEnd[name] = tag } else { ends[tag].first = nextEnd[name] }
    }
    return ends
}

/// Text ohne Systemanteile oder `nil`, wenn nichts vom Nutzer übrig bleibt.
private func userText(_ raw: String) -> String? {
    let text = withoutSystemBlocks(raw)
    // Eingebaute Befehle wie `/model` beginnen mit `command-name`,
    // Befehle an den Assistenten mit `command-message`.
    if text.hasPrefix("<command-name>") { return nil }
    if text.hasPrefix("<command-message>") {
        return ["command-name", "command-args"].compactMap { tag in
            text.range(of: "<\(tag)>").flatMap { start in
                text.range(of: "</\(tag)>", options: .backwards).flatMap { end in
                    start.upperBound < end.lowerBound
                        ? String(text[start.upperBound..<end.lowerBound]) : nil
                }
            }
        }.joined(separator: " ")
    }
    let interruptions = [
        "[Request interrupted by user]", "[Request interrupted by user for tool use]",
    ]
    return text.isEmpty || interruptions.contains(text) ? nil : text
}
