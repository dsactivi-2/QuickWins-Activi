import AppKit
import QuickWinsCore
import SwiftUI

/// Ein offener Punkt mit dem Projekt seines Eintrags.
struct OpenItem: Equatable {
    var text: String
    var project: String

    static func all(in entries: [Entry]) -> [OpenItem] {
        entries.flatMap { entry in
            entry.openLines.map { OpenItem(text: $0, project: entry.projectTitle) }
        }
    }
}

/// Eine Seite mit den Einträgen eines Tages.
struct DayPage: View {
    let model: DiaryModel
    let day: DiaryDay
    var openItems: [OpenItem] = []

    var subtitle: String {
        let year = Calendar.current.component(.year, from: day.date)
        let entries = "\(year) · " + counted(day.entries.count, "Eintrag", "Einträge")
        guard day.openCount > 0 else { return entries }
        return "\(entries), \(counted(day.openCount, "Punkt", "Punkte")) offen"
    }

    var body: some View {
        EntryPage(
            model: model, title: day.date.dayTitle, subtitle: subtitle, total: day.entries.count,
            openItems: openItems)
    }
}

struct SearchPage: View {
    let model: DiaryModel
    let hits: Hits
    let openItems: [OpenItem]

    var body: some View {
        let count = hits.entries.count
        let title = count == 0 ? "Nichts gefunden" : counted(count, "Treffer", "Treffer")
        EntryPage(
            model: model, title: title, subtitle: hits.filter.title, showsDates: true, total: count,
            openItems: openItems
        )
        .onChange(of: title, initial: true) {
            AccessibilityNotification.Announcement(title).post()
        }
    }
}

/// Überschrift und Einträge, im schmalen Fenster darunter die offenen Punkte.
private struct EntryPage: View {
    let model: DiaryModel
    let title: String
    let subtitle: String
    var showsDates = false
    /// Alle Einträge, auch die noch nicht gezeigten.
    let total: Int
    let openItems: [OpenItem]
    @FocusState private var focus: Entry.ID?
    @StateObject private var scroller = PageScroller()

    var body: some View {
        ScrollView {
            // Eine LazyVStack schätzt die Höhe und baut den Eintrag im Fokus ab, „Ende“ und Tab
            // gingen dann fehl. Deshalb baut die Seite nur `DiaryModel.pageSize` Einträge auf einmal.
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(Theme.bold(27))
                        .tracking(-0.5)
                        .foregroundStyle(Theme.title)
                        .accessibilityAddTraits(.isHeader)
                    Text(subtitle)
                        .font(Theme.text())
                        .foregroundStyle(Theme.soft)
                        .padding(.top, 6)
                        .padding(.bottom, 14)
                    if total == 0 {
                        Line()
                        Text(
                            "Kein Eintrag passt dazu. Versuche es mit weniger Wörtern oder Filtern."
                        )
                        .font(Theme.text())
                        .lineSpacing(5)
                        .foregroundStyle(Theme.ink)
                        .padding(.vertical, Theme.square)
                    }
                    ForEach(model.shown) { day in
                        if showsDates {
                            Text(day.date.fullTitle)
                                .font(Theme.text())
                                .foregroundStyle(Theme.soft)
                                .padding(.top, Theme.square)
                                .padding(.bottom, Theme.square / 2)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(day.entries) { entry in
                            EntryRow(model: model, entry: entry, focus: $focus)
                        }
                    }
                    if model.shownCount < total { MoreButton(model: model, total: total) }
                }
                .padding(.top, 18)
                .padding(.bottom, Theme.square)
                .padding(.horizontal, Theme.edge)
                if !openItems.isEmpty {
                    Line()
                    OpenList(items: openItems)
                        .padding(.vertical, 22)
                        .padding(.horizontal, Theme.edge)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ScrollProbe(scroller: scroller))
        }
        // Sonst springt Tab nach dem letzten Eintrag mitten in die Seite statt zur Suche.
        .focusSection()
        .onKeyPress(keys: Set(PageScroller.steps.keys)) { scroller.scroll($0.key) }
        .onChange(of: model.focusRequest) { _, entry in
            guard let entry else { return }
            focus = entry
            model.focusRequest = nil
        }
    }
}

/// Steht unter den gezeigten Einträgen. Tab erreicht den Knopf auch ohne die Systemeinstellung
/// „Tastaturnavigation“, sonst kämen Nutzer ohne Maus nicht an die übrigen Einträge.
private struct MoreButton: View {
    let model: DiaryModel
    let total: Int
    @FocusState private var isFocused: Bool
    @StateObject private var scroller = PageScroller()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Line()
            Button("Weitere anzeigen (\(model.shownCount) von \(total))", action: model.showMore)
                .buttonStyle(PlainButton())
                .focusable(false)
                .background(ScrollProbe(scroller: scroller))
                .focusable()
                .focused($isFocused)
                .onChange(of: isFocused) { if isFocused { scroller.reveal() } }
                .onKeyPress(keys: [.return, .space]) { _ in
                    model.showMore()
                    return .handled
                }
                .modifier(FocusFrame(isFocused: isFocused))
                .padding(.vertical, Theme.square)
        }
    }
}

/// „Noch offen“ rechts neben den Einträgen.
struct OpenPanel: View {
    let items: [OpenItem]
    @FocusState private var isFocused: Bool
    @StateObject private var scroller = PageScroller()

    var body: some View {
        // Nur eine zu lange Liste braucht den Fokus, sonst wäre ihr Ende ohne Maus nicht erreichbar.
        ViewThatFits(in: .vertical) {
            OpenList(items: items)
                .padding(.vertical, 30)
                .padding(.horizontal, 24)
            // Zusammen mit dem Platz für den Fokusrahmen dieselben Abstände wie oben.
            ScrollView {
                OpenList(items: items)
                    .padding(.vertical, 24)
                    .padding(.horizontal, 18)
                    .background(ScrollProbe(scroller: scroller))
            }
            .accessibilityLabel("Noch offen")
            .focusable()
            .focused($isFocused)
            .onKeyPress(keys: Set(PageScroller.steps.keys)) { scroller.scroll($0.key) }
            .modifier(FocusFrame(isFocused: isFocused))
            .padding(6)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Alle offenen Punkte mit ihrem Projekt. Die Kästchen sind nur Anzeige.
private struct OpenList: View {
    let items: [OpenItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Noch offen")
                .font(Theme.bold(17))
                .foregroundStyle(Theme.title)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, Theme.square / 2)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                Line()
                HStack(alignment: .top, spacing: 15) {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(Theme.soft, lineWidth: 1.5)
                        .frame(width: 17, height: 17)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.text)
                            .font(Theme.text())
                            .lineSpacing(5)
                            .foregroundStyle(Theme.ink)
                        Text(item.project)
                            .font(Theme.text(14))
                            .foregroundStyle(Theme.soft)
                    }
                    .textSelection(.enabled)
                }
                .padding(.vertical, 13)
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityLabel("\(item.text), Projekt: \(item.project)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Blättert mit den Pfeiltasten und holt den Eintrag im Fokus ins Bild. SwiftUI kann unter macOS 14
/// nur zu ganzen Einträgen springen, das Ende eines langen Eintrags wäre ohne Maus nicht erreichbar.
@MainActor
final class PageScroller: ObservableObject {
    /// Strecke je Taste, abhängig von der sichtbaren Höhe.
    static let steps: [KeyEquivalent: (CGFloat) -> CGFloat] = [
        .downArrow: { _ in Theme.square * 2 },
        .upArrow: { _ in -Theme.square * 2 },
        .pageDown: { $0 - Theme.square * 2 },
        .pageUp: { Theme.square * 2 - $0 },
        .home: { _ in -.infinity },
        .end: { _ in .infinity },
    ]
    weak var view: NSView?

    func scroll(_ key: KeyEquivalent) -> KeyPress.Result {
        guard let scrollView = view?.enclosingScrollView, let page = scrollView.documentView,
            let step = Self.steps[key]
        else { return .ignored }
        let clip = scrollView.contentView
        let start = -clip.contentInsets.top
        let end = max(
            start, page.frame.height + clip.contentInsets.bottom - clip.bounds.height)
        let y = min(max(start, clip.bounds.minY + step(clip.bounds.height)), end)
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: y))
        scrollView.reflectScrolledClipView(clip)
        return .handled
    }

    /// Holt die Ansicht ins Bild, von einer zu hohen den Anfang.
    func reveal() {
        guard let view, let clip = view.enclosingScrollView?.contentView else { return }
        let space = Theme.square / 2
        let height = min(view.bounds.height + 2 * space, clip.bounds.height)
        let top = view.isFlipped ? -space : view.bounds.height + space - height
        view.scrollToVisible(NSRect(x: 0, y: top, width: 1, height: height))
    }
}

/// Unsichtbare Ansicht, über die `PageScroller` die umgebende Bildlaufansicht findet.
struct ScrollProbe: NSViewRepresentable {
    final class ProbeView: NSView {}

    let scroller: PageScroller

    func makeNSView(context: Context) -> NSView {
        let view = ProbeView()
        view.setAccessibilityElement(false)
        scroller.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

/// Projekt und Uhrzeit, darunter der Text, unten die Quelle.
struct EntryRow: View {
    let model: DiaryModel
    let entry: Entry
    @FocusState.Binding var focus: Entry.ID?
    @FocusState private var button: Action?
    @StateObject private var scroller = PageScroller()

    private enum Action: String {
        case edit = "bearbeiten"
        case delete = "löschen"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(entry.projectTitle)
                    .font(Theme.bold(17))
                    .foregroundStyle(Theme.title)
                    .accessibilityLabel("Projekt: \(entry.projectTitle)")
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text(entry.createdAt.timeTitle)
                    .font(Theme.text())
                    .foregroundStyle(Theme.soft)
                    .accessibilityLabel("\(entry.createdAt.timeTitle) Uhr")
            }
            Text(entry.summary)
                .font(Theme.text())
                .lineSpacing(5)
                .foregroundStyle(Theme.ink)
                .textSelection(.enabled)
                .frame(maxWidth: 610, alignment: .leading)
                .padding(.top, 6)
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                Text(entry.source.title)
                    .accessibilityLabel("Quelle: \(entry.source.title)")
                if entry.isEditedByHand && entry.source != .manual {
                    Text("Von Hand geändert")
                }
                Spacer(minLength: 0)
                actionButton("Bearbeiten", .edit, perform: edit)
                actionButton("Löschen", .delete, perform: askToDelete)
            }
            .font(Theme.text(14))
            .foregroundStyle(Theme.soft)
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Eintrag, \(entry.createdAt.timeTitle) Uhr, \(entry.projectTitle)")
        .accessibilityAction(named: "Bearbeiten", edit)
        .accessibilityAction(named: "Löschen", askToDelete)
        .contentShape(.rect)
        .background(ScrollProbe(scroller: scroller))
        .focusable()
        .focused($focus, equals: entry.id)
        // Einen Schritt später: Nach dem Löschen oder Nachladen steht der Ort erst dann fest.
        .onChange(of: focus) { if focus == entry.id { Task { scroller.reveal() } } }
        .onChange(of: button) { if button != nil { scroller.reveal() } }
        .modifier(FocusFrame(isFocused: focus == entry.id))
        .padding(.vertical, Theme.square)
        .overlay(alignment: .top) { Line() }
        .onKeyPress(.return) {
            edit()
            return .handled
        }
        .onDeleteCommand(perform: askToDelete)
    }

    private func edit() { model.edit(entry) }
    private func askToDelete() { model.deletion = entry }

    private func actionButton(
        _ title: String, _ action: Action, perform: @escaping () -> Void
    ) -> some View {
        Button(title, action: perform)
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .focused($button, equals: action)
            .accessibilityLabel("Eintrag zu \(entry.projectTitle) \(action.rawValue)")
    }
}
