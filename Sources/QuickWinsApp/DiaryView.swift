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
            .sheet(item: $model.draft) {
                EntryEditor(model: model, draft: $0, maxHeight: window.size.height)
            }
        }
        .background(Theme.page)
        // Die Fensterknöpfe stehen auf der Seitenleiste, eine eigene Titelleiste gibt es nicht.
        .ignoresSafeArea()
        .alert(
            "Eintrag löschen?", isPresented: isPresent($model.deletion), presenting: model.deletion
        ) { entry in
            // Die Eingabetaste behält den Eintrag, wie bei „Änderungen verwerfen?“.
            Button("Abbrechen", role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button("Löschen (⌘D)") { Task { await model.delete(entry) } }.keyboardShortcut("d")
        } message: { entry in
            Text(
                "\(entry.projectTitle), \(entry.createdAt.fullTitle), \(entry.createdAt.timeTitle) "
                    + "Uhr. Der Text wird entfernt und lässt sich nicht zurückholen.")
        }
        .background {
            // Zwei Hinweise an derselben Ansicht verdrängen einander.
            Color.clear.alert(
                "Nicht gelöscht", isPresented: isPresent($model.deletionFailure),
                presenting: model.deletionFailure
            ) { _ in
                Button("OK") {}
            } message: {
                Text($0)
            }
        }
    }

    private var hasEntries: Bool { !model.diary.days.isEmpty }

    private func isPresent<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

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
                action: "Erneut versuchen", perform: { Task { await model.refresh() } })
        } else if model.isReading {
            Text("Das Tagebuch wird geöffnet.")
                .font(Theme.text())
                .foregroundStyle(Theme.soft)
        } else if !hasEntries {
            NoticePage(
                title: "Hier beginnt dein Tagebuch",
                text: """
                    Noch steht nichts drin. Sobald eine Sitzung mit einem verbundenen Agenten \
                    endet, erscheint hier ein Eintrag. Den ersten kannst du auch selbst schreiben.
                    """,
                action: "Ersten Eintrag schreiben", showsMark: true, perform: model.newEntry)
        } else {
            let openItems = OpenItem.all(in: model.shown.flatMap(\.entries))
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.square) {
                        SearchField(text: $model.filter.text, isFocused: $isSearchFocused)
                        FilterMenu(name: "Projekt", value: model.filter.project ?? "Alle Projekte")
                        {
                            ProjectPicker(model: model)
                        }
                        FilterMenu(
                            name: "Quelle", value: model.filter.source?.title ?? "Alle Quellen"
                        ) {
                            SourcePicker(model: model)
                        }
                    }
                    .padding(.top, 30)
                    .padding(.bottom, Theme.square / 2)
                    .padding(.horizontal, Theme.edge)
                    page(openItems: isNarrow ? openItems : [])
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if !isNarrow && !openItems.isEmpty {
                    Line(width: 1)
                    OpenPanel(items: openItems)
                        .frame(width: 270)
                        // Wie die Seite daneben beginnt die Liste bei jedem Tag wieder oben.
                        .id(model.hits == nil ? model.selectedDay : nil)
                }
            }
        }
    }

    @ViewBuilder private func page(openItems: [OpenItem]) -> some View {
        if let hits = model.hits {
            SearchPage(model: model, hits: hits, openItems: openItems)
        } else if let day = model.currentDay {
            DayPage(model: model, day: day, openItems: openItems)
                .id(day.id)
        } else {
            Theme.page
        }
    }
}

/// Auswahl neben der Suche, so ruhig wie Nebentext.
private struct FilterMenu<Content: View>: View {
    let name: String
    let value: String
    @ViewBuilder let content: Content
    @FocusState private var isFocused: Bool

    var body: some View {
        Menu {
            content.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 5) {
                Text(value).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").imageScale(.small).accessibilityHidden(true)
            }
            .font(Theme.text(14))
            .foregroundStyle(Theme.soft)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .frame(maxWidth: 130, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .focused($isFocused)
        .modifier(FocusFrame(isFocused: isFocused))
        .accessibilityLabel("Nach \(name) filtern")
        .accessibilityValue(value)
        .help("Nach \(name) filtern")
    }
}

/// Dieselbe Auswahl steht neben der Suche und im Menü „Filter“.
struct ProjectPicker: View {
    @Bindable var model: DiaryModel

    var body: some View {
        let gone = model.filter.project.map { model.diary.projects.contains($0) ? [] : [$0] } ?? []
        Picker("Projekt", selection: $model.filter.project) {
            Text("Alle Projekte").tag(String?.none)
            ForEach(gone + model.diary.projects, id: \.self) { Text($0).tag(String?.some($0)) }
        }
    }
}

struct SourcePicker: View {
    @Bindable var model: DiaryModel

    var body: some View {
        let gone = model.filter.source.map { model.diary.sources.contains($0) ? [] : [$0] } ?? []
        Picker("Quelle", selection: $model.filter.source) {
            Text("Alle Quellen").tag(Source?.none)
            ForEach(gone + model.diary.sources, id: \.self) {
                Text($0.title).tag(Source?.some($0))
            }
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
    let model: DiaryModel
    @FocusState private var isFocused: Bool

    /// Während der Suche ist kein Tag gewählt. Ein Klick auf einen Tag beendet sie.
    private var selection: Binding<Date?> {
        Binding(
            get: { model.filter.isActive ? nil : model.selectedDay },
            set: { if let day = $0 { model.open(day) } }
        )
    }

    var body: some View {
        List(selection: selection) {
            ForEach(model.diary.months) { month in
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
