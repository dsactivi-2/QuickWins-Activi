import QuickWinsCore
import SwiftUI

/// Das aufgeschlagene Notizbuch: links der Deckel mit Suche und Tagen, rechts die Seite.
struct DiaryView: View {
    @Bindable var model: DiaryModel
    @FocusState.Binding var isSearchFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 236)
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(.rect(cornerRadius: 2))
                .padding([.vertical, .trailing], Theme.square / 2)
        }
        .background(Cover().ignoresSafeArea())
        .sheet(item: $model.draft) { EntryEditor(model: model, draft: $0) }
    }

    private var sidebar: some View {
        VStack(spacing: Theme.square) {
            CoverLabel()
            if model.failure == nil && !model.days.isEmpty {
                SearchField(text: $model.searchText, isFocused: $isSearchFocused)
                Button(action: model.newEntry) {
                    Text("Neuer Eintrag").frame(maxWidth: .infinity)
                }
                .buttonStyle(InkButtonStyle(color: Theme.coverInk, background: Theme.cover))
                .help("Neuer Eintrag (⌘N)")
                DayList(model: model)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, Theme.square)
        .padding(.horizontal, Theme.square / 2)
    }

    @ViewBuilder private var page: some View {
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
                action: "Ersten Eintrag schreiben", perform: model.newEntry)
        } else if model.isSearching {
            SearchPage(model: model)
        } else if let day = model.currentDay {
            DayPage(day: day, edit: model.edit)
                .id(day.id)
        } else {
            Paper()
        }
    }
}

/// Etikett auf dem Deckel.
private struct CoverLabel: View {
    var body: some View {
        Text("Tagebuch")
            .font(Theme.handwriting(20))
            .foregroundStyle(Theme.pen)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(Theme.paper)
            .overlay { Rectangle().strokeBorder(Theme.red, lineWidth: 1.5).padding(4) }
            .accessibilityAddTraits(.isHeader)
    }
}

private struct SearchField: View {
    @Binding var text: String
    @FocusState.Binding var isFocused: Bool
    @FocusState private var isClearFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.coverSoft)
                .accessibilityHidden(true)
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .foregroundStyle(Theme.coverInk)
                .tint(Theme.coverInk)
                .accessibilityLabel("Einträge durchsuchen")
                .background(alignment: .leading) {
                    // Den eigenen Platzhalter dimmt macOS unter den nötigen Kontrast.
                    if text.isEmpty {
                        Text("Suchen").foregroundStyle(Theme.coverSoft).accessibilityHidden(true)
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
                .foregroundStyle(Theme.coverSoft)
                .focused($isClearFocused)
                .modifier(FocusFrame(isFocused: isClearFocused, color: Theme.coverInk))
            }
        }
        .font(Theme.text(14))
        .padding(8)
        .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.coverSoft, lineWidth: 1) }
        .modifier(FocusFrame(isFocused: isFocused, color: Theme.coverInk))
        .help("Suchen (⌘F)")
    }
}

/// Register mit allen Tagen, nach Monaten.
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
                    .font(Theme.bold(12))
                    .foregroundStyle(Theme.coverSoft)
                    .padding(.top, 8)
                    .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Theme.cover)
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
        .modifier(FocusFrame(isFocused: isFocused, color: Theme.coverInk))
        .padding(.bottom, Theme.square / 2)
        .accessibilityLabel("Tage")
    }
}

private struct DayRow: View {
    let day: DiaryDay
    let isSelected: Bool

    var body: some View {
        HStack {
            Text(day.date.shortTitle).font(isSelected ? Theme.bold(14) : Theme.text(14))
            Spacer()
            if day.openCount > 0 {
                Text("\(day.openCount) offen").font(Theme.text(12))
            }
        }
        .foregroundStyle(isSelected ? Theme.ink : Theme.coverInk)
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
        .listRowSeparator(.hidden)
        .listRowBackground(
            HStack(spacing: 0) {
                Rectangle().fill(isSelected ? Theme.red : Theme.cover).frame(width: 4)
                Rectangle().fill(isSelected ? Theme.paper : Theme.cover)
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
    let perform: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.square) {
                Text(title)
                    .font(Theme.handwriting(26))
                    .foregroundStyle(Theme.pen)
                    .accessibilityAddTraits(.isHeader)
                DoubleRule()
                Text(text)
                    .font(Theme.text(16))
                    .lineSpacing(5)
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                Button(action, action: perform)
                    .buttonStyle(InkButtonStyle(isPrimary: true))
                    .keyboardShortcut(.defaultAction)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.leading, Theme.marginWidth + Theme.square)
            .padding(.trailing, Theme.square)
            .padding(.vertical, Theme.square * 3)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Paper())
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
