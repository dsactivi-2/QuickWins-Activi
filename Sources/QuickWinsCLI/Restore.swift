import ArgumentParser
import Foundation
import QuickWinsCore

struct Restore: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Ersetzt das Tagebuch durch eine Sicherung.",
        discussion: """
            Die Sicherung wird zuerst geprüft. Dann wird das bisherige Tagebuch daneben gesichert \
            und erst danach ersetzt.

            Beispiel: quickwins restore ~/Documents/tagebuch-sicherung.sqlite
            """)

    @Argument(help: "Datei, die mit „quickwins backup“ entstanden ist.", completion: .file())
    var datei: String

    func run() throws {
        let diary = try Store.defaultURL()
        let previous = try Store.restore(from: URL(filePath: datei), to: diary)
        print("Wiederhergestellt: \(diary.path)")
        if let previous { print("Bisheriges Tagebuch: \(previous.path)") }
    }
}
