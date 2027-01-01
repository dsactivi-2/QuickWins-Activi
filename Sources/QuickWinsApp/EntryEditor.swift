import AppKit
import QuickWinsCore
import SwiftUI

struct EntryEditor: View {
    let model: DiaryModel
    @Bindable var draft: EntryDraft
    /// Höhe des Fensters. Größer wird das Formular nicht, sonst ragten die Knöpfe aus dem Bild.
    let maxHeight: CGFloat
    @FocusState private var focus: Field?

    private enum Field { case project, summary, openItems }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(draft.isNew ? "Neuer Eintrag" : "Eintrag bearbeiten")
                    .font(Theme.bold(22))
                    .tracking(-0.4)
                    .foregroundStyle(Theme.title)
                    .accessibilityAddTraits(.isHeader)
                Text(
                    "\(draft.original.createdAt.fullTitle), \(draft.original.createdAt.timeTitle) Uhr"
                        + " · \(draft.original.source.title)"
                )
                .font(Theme.text(14))
                .foregroundStyle(Theme.soft)
            }
            ScrollViewReader { page in
                ScrollView {
                    fields
                        // Platz für den Fokusrahmen, den die Bildlaufansicht sonst abschneidet.
                        .padding(6)
                }
                .padding(-6)
                .onChange(of: focus) { _, field in
                    if let field { page.scrollTo(field) }
                }
                .onChange(of: draft.failure) { _, failure in
                    guard let failure else { return }
                    page.scrollTo(Self.failureID)
                    AccessibilityNotification.Announcement("Nicht gespeichert: \(failure)").post()
                }
            }
            HStack(spacing: Theme.square / 2) {
                Text(draft.isSaving ? "Wird gesichert …" : "⌘S sichert, Esc bricht ab")
                    .font(Theme.text(14))
                    .foregroundStyle(Theme.soft)
                Spacer()
                Button("Abbrechen", role: .cancel, action: model.cancelDraft)
                    .buttonStyle(PlainButton())
                    .keyboardShortcut(.cancelAction)
                    .disabled(draft.isSaving)
                Button("Sichern") { Task { await model.save(draft) } }
                    .buttonStyle(PlainButton(isPrimary: true))
                    .keyboardShortcut("s")
                    .disabled(!draft.canSave || draft.isSaving)
            }
        }
        .padding(28)
        .frame(width: 560)
        .frame(maxHeight: maxHeight)
        .background(Theme.page)
        .interactiveDismissDisabled()
        .task(id: draft.isSaving) {
            // Meist ist es sofort gesichert. Vorgelesen wird nur, wenn das Tagebuch belegt ist.
            guard draft.isSaving, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            AccessibilityNotification.Announcement("Wird gesichert").post()
        }
        .alert("Änderungen verwerfen?", isPresented: $draft.asksToDiscard) {
            // Die Eingabetaste behält den Text, ⌘D verwirft wie in anderen Mac-Programmen.
            Button("Weiter bearbeiten", role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button("Verwerfen (⌘D)") { model.draft = nil }.keyboardShortcut("d")
        } message: {
            Text("Der geänderte Text geht dabei verloren.")
        }
    }

    private static let failureID = "Fehlermeldung"

    private var fields: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let failure = draft.failure {
                Label("Nicht gespeichert: \(failure)", systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.bold(15))
                    .foregroundStyle(Theme.title)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .id(Self.failureID)
            }
            field("Projekt", .project) {
                TextField("Projekt", text: $draft.project, prompt: Text(verbatim: ""))
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Projekt")
                    .padding(.horizontal, 5)
            }
            field("Was wurde erledigt? (Pflichtfeld)", .summary) {
                editor($draft.summary, "Was wurde erledigt? Pflichtfeld", height: 100)
            }
            field("Noch offen, ein Punkt je Zeile", .openItems) {
                editor($draft.openItems, "Noch offen, ein Punkt je Zeile", height: 60)
            }
        }
    }

    private func field(_ label: String, _ field: Field, @ViewBuilder content: () -> some View)
        -> some View
    {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(Theme.bold())
                .foregroundStyle(Theme.title)
                .accessibilityHidden(true)
            content()
                .font(Theme.text())
                .foregroundStyle(Theme.ink)
                .focused($focus, equals: field)
                .padding(.vertical, 10)
                .padding(.horizontal, 7)
                .overlay {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.field, lineWidth: 1.5)
                }
                .modifier(FocusFrame(isFocused: focus == field))
        }
        .id(field)
    }

    /// Tab wechselt das Feld, statt einen Tabulator einzufügen. Sonst käme man ohne Maus nicht weiter.
    private func editor(_ text: Binding<String>, _ label: String, height: CGFloat) -> some View {
        TextEditor(text: text)
            .scrollContentBackground(.hidden)
            .tint(Theme.accent)
            .lineSpacing(4)
            .frame(height: height)
            .accessibilityLabel(label)
            .onKeyPress(keys: [.tab, KeyEquivalent("\u{19}")]) { press in
                if press.modifiers.contains(.shift) {
                    NSApp.keyWindow?.selectPreviousKeyView(nil)
                } else {
                    NSApp.keyWindow?.selectNextKeyView(nil)
                }
                return .handled
            }
    }
}
