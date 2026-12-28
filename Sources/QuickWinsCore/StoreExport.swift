import Foundation

/// Formate für den Export. Gelöschte Einträge fehlen darin, sie haben keinen Inhalt mehr.
public enum ExportFormat: Sendable {
    case json
    case markdown

    /// Schreibt alle Einträge in eine neue Datei, neueste zuerst.
    public func export(_ store: Store, to url: URL) throws {
        let entries = try store.list()
        let data =
            switch self {
            case .json: try json(entries)
            case .markdown: Data(markdown(entries).utf8)
            }
        try writeNew(data, to: url.path)
    }

    /// Feldnamen wie in `Entry`. Zeiten in UTC mit Millisekunden. Ohne Sitzung fehlt `sessionID`.
    private func json(_ entries: [Entry]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
            try container.encode(date.formatted(style))
        }
        return try encoder.encode(entries)
    }

    /// Ein Abschnitt je Tag in der Zeitzone des Rechners. Texte stehen als Zitat, damit Markdown
    /// darin, etwa ein offener Codeblock oder eine Überschrift, am Ende des Eintrags aufhört.
    func markdown(_ entries: [Entry], timeZone: TimeZone = .current) -> String {
        let day = formatter("yyyy-MM-dd", timeZone)
        let time = formatter("HH:mm", timeZone)
        var text = "# Tagebuch\n"
        var lastDay = ""
        for entry in entries {
            let entryDay = day.string(from: entry.createdAt)
            if entryDay != lastDay { text += "\n## \(entryDay)\n" }
            lastDay = entryDay
            let project = entry.project.split(whereSeparator: \.isNewline).joined(separator: " ")
            text += "\n### \(time.string(from: entry.createdAt)) \(project)"
            text += " (\(entry.source.rawValue))\n\n\(quote(entry.summary))"
            if !entry.openItems.isEmpty { text += "\n**Offen:**\n\n\(quote(entry.openItems))" }
        }
        return text
    }

    private func quote(_ text: String) -> String {
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines.map { $0.isEmpty ? ">\n" : "> \($0)\n" }.joined()
    }

    private func formatter(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }
}
