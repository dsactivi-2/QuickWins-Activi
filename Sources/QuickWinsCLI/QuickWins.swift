import ArgumentParser
import QuickWinsCore

/// Jeder Befehl bekommt eine eigene Datei und hier genau eine Zeile.
@main
struct QuickWins: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "quickwins",
        abstract: "Arbeitstagebuch, das sich aus Agenten-Sitzungen füllt.",
        version: quickWinsVersion,
        subcommands: [
            Backup.self,
            Restore.self,
            Export.self,
        ]
    )
}
