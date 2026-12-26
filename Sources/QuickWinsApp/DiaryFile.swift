import Foundation
import QuickWinsCore

/// Einziger Weg der App ins Tagebuch. Öffnet, liest und schreibt nacheinander abseits des Main
/// Threads, ein gesperrtes Tagebuch hält die Oberfläche nicht an.
actor DiaryFile {
    struct Missing: LocalizedError {
        let path: String

        var errorDescription: String? {
            "Die Datei \(path) fehlt. Lege sie zurück und versuche es erneut. Beim nächsten Start "
                + "der App beginnt sonst ein leeres Tagebuch."
        }
    }

    private struct Identity: Equatable {
        var device: dev_t
        var number: ino_t
    }

    private let locate: @Sendable () throws -> URL
    private var opened: (store: Store, identity: Identity)?
    private var hasBeenOpen = false
    private var entries: [UUID: Entry] = [:]
    private var lastChange: Store.Change?
    private var version = 0

    init(locate: @escaping @Sendable () throws -> URL) {
        self.locate = locate
    }

    /// - Returns: der jetzige Stand oder `nil`, wenn er noch `known` entspricht
    func read(since known: Int) throws -> Diary? {
        try withStore { try read(since: known, from: $0) }
    }

    private func read(since known: Int, from store: Store) throws -> Diary? {
        // Die letzte bekannte Änderung wird mitgelesen. Fehlt sie, wurde sie überholt oder der Inhalt
        // ersetzt, etwa aus einem Backup. Dann zählt nur ein neuer Blick auf alles.
        var changes = try store.changes(since: (lastChange?.number ?? 1) - 1)
        if let lastChange, changes.first == lastChange {
            changes.removeFirst()
        } else if lastChange != nil {
            changes = try store.changes(since: 0)
            entries = [:]
            lastChange = nil
            version += 1
        }
        if !changes.isEmpty || version == 0 {
            for change in changes {
                entries[change.entry.id] = change.entry.deletedAt == nil ? change.entry : nil
            }
            lastChange = changes.last
            version += 1
        }
        return version == known ? nil : Diary(version: version, entries: entries.values)
    }

    /// - Parameter original: die Fassung, die im Formular stand, `nil` bei einem neuen Eintrag
    func save(_ entry: Entry, replacing original: Entry?) throws -> Entry {
        var entry = entry
        entry.project = redact(entry.project)
        entry.summary = redact(entry.summary)
        entry.openItems = redact(entry.openItems)
        return try withStore { store in
            guard let original else { return try store.upsert(entry) }
            return try store.update(entry, expected: original)
        }
    }

    func delete(_ entry: Entry) throws {
        try withStore { try $0.delete(entry.id, expected: entry) }
    }

    /// SQLite gibt eine Verbindung für immer auf, wenn die Datei zwischendurch weg war. Nach einem
    /// solchen Fehler öffnet der nächste Versuch neu.
    private func withStore<Result>(_ work: (Store) throws -> Result) throws -> Result {
        do {
            return try work(open())
        } catch let error as StoreError {
            throw error
        } catch {
            opened = nil
            throw error
        }
    }

    /// Öffnet neu, wenn unter demselben Namen inzwischen eine andere Datei liegt.
    private func open() throws -> Store {
        let url = try locate()
        let identity = Self.identity(url)
        if hasBeenOpen, identity == nil { throw Missing(path: url.path) }
        if let opened, opened.identity == identity { return opened.store }
        let store = try Store(url: url)
        guard let identity = Self.identity(url) else { throw Missing(path: url.path) }
        opened = (store, identity)
        hasBeenOpen = true
        return store
    }

    private static func identity(_ url: URL) -> Identity? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return Identity(device: info.st_dev, number: info.st_ino)
    }
}

/// Meldung für Menschen. Fehler von SQLite und Dateisystem sagen allein zu wenig.
func readable(_ error: any Error) -> String {
    if let text = (error as? any LocalizedError)?.errorDescription { return text }
    return "Das Tagebuch ist beschädigt, gesperrt oder gerade nicht erreichbar. "
        + "Technischer Hinweis: \(error.localizedDescription)"
}
