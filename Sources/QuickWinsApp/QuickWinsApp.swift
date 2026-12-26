import AppKit
import QuickWinsCore
import SwiftUI

@main
struct QuickWinsApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @FocusState private var isSearchFocused: Bool
    private let model = DiaryModel(file: DiaryFile { try Store.defaultURL() })

    init() {
        Theme.registerFonts()
    }

    var body: some Scene {
        Window("Tagebuch", id: "tagebuch") {
            DiaryView(model: model, isSearchFocused: $isSearchFocused)
                .frame(minWidth: 760, minHeight: 480)
                .task { await model.follow() }
        }
        .windowStyle(.hiddenTitleBar)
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
            // Auch ohne die Systemeinstellung „Tastaturnavigation“ mit der Tastatur erreichbar.
            CommandMenu("Filter") {
                ProjectPicker(model: model)
                SourcePicker(model: model)
                Divider()
                Button("Suche und Filter aufheben") { model.filter = EntryFilter() }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Ohne `.app`-Paket startet macOS das Programm sonst ohne Menü und ohne Tastatureingaben.
    func applicationWillFinishLaunching(_ notification: Notification) {
        guard Bundle.main.bundleURL.pathExtension != "app" else { return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
