import AppKit
import QuickWinsCore
import SwiftUI

@main
struct QuickWinsApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @FocusState private var isSearchFocused: Bool
    private let model = SampleData.model(SampleData.entries())

    init() {
        Theme.registerFonts()
    }

    var body: some Scene {
        Window("Tagebuch", id: "tagebuch") {
            DiaryView(model: model, isSearchFocused: $isSearchFocused)
                .frame(minWidth: 760, minHeight: 480)
        }
        .defaultSize(width: 1040, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                // Ohne `.disabled`: SwiftUI aktualisiert die Sperre erst beim Öffnen des Menüs, ⌘N
                // bliebe nach einem behobenen Fehler tot. `newEntry()` prüft selbst.
                Button("Neuer Eintrag", action: model.newEntry).keyboardShortcut("n")
            }
            CommandGroup(after: .textEditing) {
                Button("Suchen") { isSearchFocused = true }.keyboardShortcut("f")
            }
            CommandGroup(replacing: .help) {}
            CommandMenu("Beispieldaten") {
                Button("Gefülltes Tagebuch") {
                    model.show(SampleData.model(SampleData.entries()))
                }
                Button("Leeres Tagebuch") { model.show(SampleData.model([])) }
                Button("Tagebuch mit Fehler") {
                    model.show(
                        DiaryModel(load: { throw SampleData.UnreadableFile() }, store: { _ in }))
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Ohne `.app`-Paket startet macOS das Programm sonst ohne Menü und ohne Tastatureingaben.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
