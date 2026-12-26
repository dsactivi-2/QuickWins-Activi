import QuickWinsCore
import SwiftUI

/// Links Zeichen, „Neuer Eintrag“ und Tage, in der Mitte Suche und Einträge, rechts die offenen Punkte.
struct DiaryView: View {
    @Bindable var model: DiaryModel
    @FocusState.Binding var isSearchFocused: Bool

    var body: some View {
        GeometryReader { window in
            let isNarrow = window.size.width <= Theme.narrowWidth
            HStack(spacing: 0) {
                sidebar
                    .frame(width: isNarrow ? 210 : 236)
                    .background(Theme.side)
                Line(width: 1)
                content(isNarrow: isNarrow)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.page)
        // Die Fensterknöpfe stehen auf der Seitenleiste, eine eigene Titelleiste gibt es nicht.
        .ignoresSafeArea()
        .sheet(item: $model.draft) { EntryEditor(model: model, draft: $0) }
    }

    private var hasEntries: Bool { model.failure == nil && !model.days.isEmpty }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                Mark.logo(width: 24)
                Text("Tagebuch")
                    .font(Theme.bold(19))
                    .tracking(-0.4)
                    .foregroundStyle(Theme.title)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.square)
            if hasEntries {
                Button(action: model.newEntry) {
                    Text("Neuer Eintrag").frame(maxWidth: .infinity)
                }
                .buttonStyle(PlainButton(isPrimary: true))
                .help("Neuer Eintrag (⌘N)")
                .padding(.horizontal, Theme.square)
                .padding(.vertical, Theme.square)
                DayList(model: model)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 54)
    }

    @ViewBuilder private func content(isNarrow: Bool) -> some View {
        if let failure = model.failure {
            NoticePage(
                title: "Das Tagebuch lässt sich nicht öffnen", text: failure,
                action: "Erneut versuchen", perform: model.reload)
        } else if model.days.isEmpty {
            NoticePage(
                title: "Hier beginnt dein Tagebuch",
                text: """
                    Noch steht nichts drin. Sobald eine Sitzung mit einem verbundenen Agenten \
                    endet, erscheint hier ein Eintrag. Den ersten kannst du auch selbst schreiben.
                    """,
                action: "Ersten Eintrag schreiben", showsMark: true, perform: model.newEntry)
        } else {
            let results = model.isSearching ? model.results : []
            let shown = model.isSearching ? results.flatMap(\.entries) : model.currentDay?.entries
            let openItems = OpenItem.all(in: shown ?? [])
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    SearchField(text: $model.searchText, isFocused: $isSearchFocused)
                        .padding(.top, 30)
                        .padding(.bottom, Theme.square / 2)
                        .padding(.horizontal, Theme.edge)
                    page(results: results, openItems: isNarrow ? openItems : [])
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if !isNarrow && !openItems.isEmpty {
                    Line(width: 1)
                    OpenPanel(items: openItems)
                        .frame(width: 270)
                        // Wie die Seite daneben beginnt die Liste bei jedem Tag wieder oben.
                        .id(model.isSearching ? nil : model.selectedDay)
                }
            }
        }
    }

    @ViewBuilder private func page(results: [DiaryDay], openItems: [OpenItem]) -> some View {
        if model.isSearching {
            SearchPage(model: model, results: results, openItems: openItems)
        } else if let day = model.currentDay {
            DayPage(day: day, openItems: openItems, edit: model.edit)
                .id(day.id)
        } else {
            Theme.page
        }
    }
}

private struct SearchField: View {
    @Binding var text: String
    @FocusState.Binding var isFocused: Bool
    @FocusState private var isClearFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .foregroundStyle(Theme.ink)
                .tint(Theme.accent)
                .accessibilityLabel("Einträge durchsuchen")
                .background(alignment: .leading) {
                    // Den eigenen Platzhalter dimmt macOS unter den nötigen Kontrast.
                    if text.isEmpty {
                        Text("Suchen").foregroundStyle(Theme.soft).accessibilityHidden(true)
                    }
                }
                .focused($isFocused)
                .onExitCommand { text = "" }
            if !text.isEmpty {
                Button("Suche leeren", systemImage: "xmark.circle.fill") {
                    text = ""
                    isFocused = true
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(Theme.soft)
                .focused($isClearFocused)
                .modifier(FocusFrame(isFocused: isClearFocused))
            }
        }
        .font(Theme.text())
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) { Theme.field.frame(height: 1.5) }
        .modifier(FocusFrame(isFocused: isFocused))
        .help("Suchen (⌘F)")
    }
}

/// Alle Tage, nach Monaten.
private struct DayList: View {
    @Bindable var model: DiaryModel
    @FocusState private var isFocused: Bool

    private var months: [(title: String, days: [DiaryDay])] {
        model.days.chunked { $0.date.monthTitle }
    }

    /// Während der Suche ist kein Tag gewählt. Ein Klick auf einen Tag beendet sie.
    private var selection: Binding<Date?> {
        Binding(
            get: { model.isSearching ? nil : model.selectedDay },
            set: { day in
                guard let day else { return }
                model.searchText = ""
                model.selectedDay = day
            }
        )
    }

    var body: some View {
        List(selection: selection) {
            ForEach(months, id: \.title) { month in
                Text(month.title)
                    .font(Theme.text(14))
                    .foregroundStyle(Theme.soft)
                    .padding(.top, 8)
                    .padding(.horizontal, 2)
                    .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Theme.side)
                    .selectionDisabled()
                    .accessibilityAddTraits(.isHeader)
                ForEach(month.days) { day in
                    DayRow(day: day, isSelected: selection.wrappedValue == day.date)
                        .tag(day.date)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .focused($isFocused)
        .modifier(FocusFrame(isFocused: isFocused))
        .padding([.horizontal, .bottom], Theme.square / 2)
        .accessibilityLabel("Tage")
    }
}

private struct DayRow: View {
    let day: DiaryDay
    let isSelected: Bool

    var body: some View {
        HStack {
            Text(day.date.shortTitle)
                .font(isSelected ? Theme.bold() : Theme.text())
                .foregroundStyle(isSelected ? Theme.title : Theme.ink)
            Spacer()
            Text("\(day.entries.count)").foregroundStyle(Theme.soft)
        }
        .font(Theme.text())
        // Die Liste rückt ihre Zeilen selbst um 8 Punkte ein.
        .padding(.horizontal, 2)
        .frame(minHeight: 40)
        .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
        .listRowSeparator(.hidden)
        .listRowBackground(
            ZStack {
                Theme.side
                RoundedRectangle(cornerRadius: 7)
                    .fill(isSelected ? Theme.selected : Theme.side)
                    .padding(.vertical, 1)
            }
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(([day.date.fullTitle] + day.counts).joined(separator: ", "))
    }
}

/// Seite für ein leeres oder nicht lesbares Tagebuch.
private struct NoticePage: View {
    let title: String
    let text: String
    let action: String
    var showsMark = false
    let perform: () -> Void

    var body: some View {
        GeometryReader { page in
            ScrollView {
                VStack(spacing: 0) {
                    if showsMark { Mark.logo(width: 34).padding(.bottom, 18) }
                    Text(title)
                        .font(Theme.bold(22))
                        .tracking(-0.4)
                        .foregroundStyle(Theme.title)
                        .accessibilityAddTraits(.isHeader)
                    Text(text)
                        .font(Theme.text())
                        .lineSpacing(5)
                        .foregroundStyle(Theme.soft)
                        .textSelection(.enabled)
                        .padding(.top, 6)
                        .padding(.bottom, Theme.square)
                    Button(action, action: perform)
                        .buttonStyle(PlainButton(isPrimary: true))
                        .keyboardShortcut(.defaultAction)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                .padding(Theme.edge)
                .frame(maxWidth: .infinity, minHeight: page.size.height)
            }
        }
    }
}

extension Array {
    /// Teilt in Abschnitte aufeinanderfolgender Elemente mit gleichem Titel.
    func chunked(by title: (Element) -> String) -> [(title: String, days: [Element])] {
        reduce(into: []) { chunks, element in
            let key = title(element)
            if chunks.last?.title == key {
                chunks[chunks.count - 1].days.append(element)
            } else {
                chunks.append((key, [element]))
            }
        }
    }
}
