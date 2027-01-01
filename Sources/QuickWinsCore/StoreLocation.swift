import Foundation

extension Store {
    /// Speicherort des Tagebuchs. `QUICKWINS_DB` geht vor, sonst gilt der übliche Ort des Systems.
    /// Der Ordner entsteht erst mit `Store(url:)`.
    public static func defaultURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> URL {
        if let path = environment["QUICKWINS_DB"], !path.isEmpty {
            return URL(
                filePath: NSString(string: path).expandingTildeInPath, directoryHint: .notDirectory)
        }
        #if os(macOS)
            let data = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil,
                create: false)
        #else
            // Relative Pfade in XDG_DATA_HOME sind laut XDG-Spezifikation zu ignorieren.
            let data =
                if let path = environment["XDG_DATA_HOME"], path.hasPrefix("/") {
                    URL(filePath: path, directoryHint: .isDirectory)
                } else {
                    FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/share")
                }
        #endif
        return data.appending(path: "quickwins-activi/tagebuch.sqlite")
    }
}
