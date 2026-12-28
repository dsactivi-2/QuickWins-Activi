import ArgumentParser
import Foundation
import QuickWinsCore

struct Backup: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Sichert das ganze Tagebuch in eine neue Datei.",
        discussion: """
            Die Sicherung enthält alles, auch Markierungen gelöschter Einträge. Andere Programme \
            dürfen währenddessen weiterschreiben. Vorhandene Dateien werden nicht überschrieben.

            Beispiel: quickwins backup ~/Documents/tagebuch-sicherung.sqlite
            """)

    @Argument(help: "Neue Datei für die Sicherung.", completion: .file())
    var datei: String

    func run() throws {
        let url = URL(filePath: datei)
        try Store(existing: Store.defaultURL()).backup(to: url)
        print("Gesichert: \(url.path)")
    }
}
