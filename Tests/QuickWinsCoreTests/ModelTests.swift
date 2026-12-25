import Foundation
import Testing

@testable import QuickWinsCore

@Test func eintragUeberstehtJSON() throws {
    let entry = Entry(
        createdAt: Date(timeIntervalSince1970: 1_000),
        source: .claudeCode,
        sessionID: "abc",
        project: "demo",
        summary: "Größe geändert",
        isEditedByHand: true
    )
    let copy = try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(entry))
    #expect(copy == entry)
    #expect(copy.updatedAt == entry.createdAt)
}

@Test func quellenNamenBleibenStabil() {
    let names = Source.allCases.map(\.rawValue)
    #expect(names == ["claude-code", "codex", "hermes", "pi", "chatgpt", "claude-ai", "manual"])
}
