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
            folder = folder ?? line.cwd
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

/// Name des Arbeitsordners. Bei einem Git-Worktree zählt der Ordner des Hauptrepos.
private func projectName(_ folder: URL) -> String {
    // Von Claude Code angelegt. Der Pfad genügt, denn der Worktree ist oft schon gelöscht.
    let parent = folder.deletingLastPathComponent()
    if parent.path.hasSuffix("/.claude/worktrees") {
        return projectName(parent.deletingLastPathComponent().deletingLastPathComponent())
    }
    // Von Hand angelegt: `.git` ist eine Datei mit „gitdir: <repo>/.git/worktrees/<name>“.
    let marker = "gitdir: "
    if let link = try? String(contentsOf: folder.appendingPathComponent(".git"), encoding: .utf8),
        link.hasPrefix(marker)
    {
        let path = link.dropFirst(marker.count).trimmingCharacters(in: .whitespacesAndNewlines)
        let worktrees = URL(fileURLWithPath: path, relativeTo: folder).standardizedFileURL
            .deletingLastPathComponent()
        if worktrees.lastPathComponent == "worktrees" {
            let repo = worktrees.deletingLastPathComponent()
            return repo.lastPathComponent.hasPrefix(".")
                ? repo.deletingLastPathComponent().lastPathComponent
                : repo.deletingPathExtension().lastPathComponent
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
    "queue-operation", "session-owner", "system", "tools-used",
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
private let systemTags = [
    "system-reminder", "system-update", "task-notification", "conversation-checkpoint",
    "local-command-caveat", "local-command-stdout", "local-command-stderr",
    "bash-input", "bash-stdout", "bash-stderr", "background-result",
]

private func userMessage(_ content: Content) -> Session.Message? {
    let text = content.texts.compactMap(userText).joined(separator: "\n")
    return text.isEmpty ? nil : .init(role: .user, text: text)
}

/// Text ohne Systemanteile oder `nil`, wenn nichts vom Nutzer übrig bleibt.
private func userText(_ raw: String) -> String? {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    while let tag = systemTags.first(where: {
        text.hasPrefix("<\($0)>") || text.hasPrefix("<\($0) ")
    }) {
        guard let end = text.range(of: "</\(tag)>") else { return nil }
        text = text[end.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    }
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
