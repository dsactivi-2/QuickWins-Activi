import Foundation

/// Gemeinsamer Vertrag aller Module. Änderungen nur mit eigenem Issue.
public let quickWinsVersion = "0.1.0"

public enum Source: String, Codable, Sendable, CaseIterable {
    case claudeCode = "claude-code"
    case codex
    case hermes
    case pi
    case chatGPT = "chatgpt"
    case claudeAI = "claude-ai"
    case manual
}

/// Ein Tagebucheintrag. `source` und `sessionID` sind zusammen eindeutig.
public struct Entry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var createdAt: Date
    /// Grundlage für den Abgleich zwischen Geräten.
    public var updatedAt: Date
    /// Gelöschte Einträge bleiben als Markierung, damit der Abgleich sie nicht zurückholt.
    public var deletedAt: Date?
    public var source: Source
    /// Leer bei manuellen Einträgen.
    public var sessionID: String?
    public var project: String
    public var summary: String
    public var openItems: String

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        deletedAt: Date? = nil,
        source: Source,
        sessionID: String? = nil,
        project: String,
        summary: String,
        openItems: String = ""
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deletedAt = deletedAt
        self.source = source
        self.sessionID = sessionID
        self.project = project
        self.summary = summary
        self.openItems = openItems
    }
}

/// Eine Agenten-Sitzung, unabhängig vom Format des jeweiligen Programms.
public struct Session: Equatable, Sendable {
    public enum Role: String, Sendable { case user, assistant }

    public struct Message: Equatable, Sendable {
        public var role: Role
        public var text: String

        public init(role: Role, text: String) {
            self.role = role
            self.text = text
        }
    }

    public var source: Source
    public var id: String
    public var project: String
    public var endedAt: Date
    public var messages: [Message]

    public init(source: Source, id: String, project: String, endedAt: Date, messages: [Message]) {
        self.source = source
        self.id = id
        self.project = project
        self.endedAt = endedAt
        self.messages = messages
    }
}
