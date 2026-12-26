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
        let result = try Store.restore(from: URL(filePath: datei), to: diary)
        print("Wiederhergestellt: \(diary.path)")
        if let previous = result.previous { print("Bisheriges Tagebuch: \(previous.path)") }
        if !result.hasChecksum {
            let warning =
                "Achtung: \(datei) hat keine Prüfsumme, wohl weil sie von Hand kopiert wurde. "
                + "Schäden im Text der Einträge sind deshalb nicht erkennbar. "
                + "Bitte die Einträge durchsehen.\n"
            try FileHandle.standardError.write(contentsOf: Data(warning.utf8))
        }
    }
}
