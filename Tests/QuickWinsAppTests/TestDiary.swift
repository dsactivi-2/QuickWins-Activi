import Foundation
import QuickWinsCore
import Testing

@testable import QuickWinsApp

/// Echtes Tagebuch in einem eigenen Ordner, wird am Ende gelöscht. `store` steht für ein anderes
/// Programm, das dieselbe Datei benutzt.
@MainActor final class TestDiary {
    let folder = FileManager.default.temporaryDirectory.appending(path: "quickwins-\(UUID())")
    var url: URL { folder.appending(path: "tagebuch.sqlite") }
    let store: Store
    let model: DiaryModel

    init(_ entries: [Entry] = []) async throws {
        let url = folder.appending(path: "tagebuch.sqlite")
        store = try Store(url: url)
        for entry in entries { try store.upsert(entry) }
        model = DiaryModel(file: DiaryFile { url })
        await model.refresh()
    }

    /// Ersetzt die Datei durch eine, die kein Tagebuch ist.
    func damage() throws {
        try Data(repeating: 7, count: 5_000).write(to: url, options: .atomic)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }
}

/// Wartet auf etwas, das im Hintergrund entsteht, etwa Treffer der Suche.
@MainActor func eventually(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while !condition() {
        try #require(ContinuousClock.now < deadline, "nach 10 s nicht eingetreten")
        try await Task.sleep(for: .milliseconds(10))
    }
}
