import ArgumentParser
import Foundation
import QuickWinsCore

struct Export: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Schreibt alle Einträge als JSON oder Markdown in eine neue Datei.",
        discussion: """
            Die Endung bestimmt das Format: .json oder .md. Gelöschte Einträge fehlen. Zum \
            Zurückholen eignet sich nur „quickwins backup“. Vorhandene Dateien werden nicht \
            überschrieben.

            Beispiel: quickwins export ~/Documents/tagebuch.md
            """)

    @Argument(help: "Neue Datei mit der Endung .json oder .md.", completion: .file())
    var datei: String

    func validate() throws { _ = try format() }

    func run() throws {
        let url = URL(filePath: datei)
        try format().export(Store(existing: Store.defaultURL()), to: url)
        print("Exportiert: \(url.path)")
    }

    private func format() throws -> ExportFormat {
        switch URL(filePath: datei).pathExtension.lowercased() {
        case "json": .json
        case "md": .markdown
        default: throw ValidationError("Die Datei braucht die Endung .json oder .md.")
        }
    }
}
