import AppKit
import QuickWinsCore
import SwiftUI

/// Eine Seite mit allen Einträgen eines Tages.
struct DayPage: View {
    let day: DiaryDay
    let edit: (Entry) -> Void

    var body: some View {
        NotebookPage(
            title: day.date.dayTitle,
            subtitle: ([String(Calendar.current.component(.year, from: day.date))] + day.counts)
                .joined(separator: " · ")
        ) {
            ForEach(day.entries) { EntryRow(entry: $0, edit: edit) }
        }
    }
}

struct SearchPage: View {
    let model: DiaryModel

    var body: some View {
        let results = model.results
        let count = results.reduce(0) { $0 + $1.entries.count }
        let title = count == 0 ? "Nichts gefunden" : counted(count, "Treffer", "Treffer")
        NotebookPage(
            title: title,
            subtitle: "Suche nach „\(model.searchText.trimmed)“"
        ) {
            if results.isEmpty {
                Text("Kein Eintrag enthält alle diese Wörter. Versuche es mit weniger Wörtern.")
                    .font(Theme.text())
                    .foregroundStyle(Theme.ink)
                    .padding(.leading, Theme.marginWidth + Theme.square)
            }
            ForEach(results) { day in
                Text(day.date.fullTitle)
                    .font(Theme.handwriting(17))
                    .foregroundStyle(Theme.pen)
                    .padding(.leading, Theme.marginWidth + Theme.square)
                    .accessibilityAddTraits(.isHeader)
                ForEach(day.entries) { EntryRow(entry: $0, edit: model.edit) }
            }
        }
        .onChange(of: title, initial: true) {
            AccessibilityNotification.Announcement(title).post()
        }
    }
}

/// Papier, Überschrift und Doppelstrich, darunter der Inhalt.
private struct NotebookPage<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content
    @StateObject private var scroller = PageScroller()

    var body: some View {
        ScrollView {
            // Eine LazyVStack schätzt die Höhe und baut den Eintrag im Fokus ab, „Ende“ und Tab
            // gingen dann fehl.
            // shortcut: baut alle Einträge auf (1000 Treffer 2 bis 4,4 s, 10.000 rund 37 s). Mit #15
            // braucht es eine Obergrenze mit „Weitere anzeigen“, auch für Tage mit sehr vielen
            // Einträgen, und eine kurze Verzögerung beim Tippen in der Suche.
            VStack(alignment: .leading, spacing: Theme.square * 1.5) {
                VStack(alignment: .leading, spacing: Theme.square / 2) {
                    Text(title)
                        .font(Theme.handwriting(28))
                        .foregroundStyle(Theme.pen)
                        .accessibilityAddTraits(.isHeader)
                    Text(subtitle)
                        .font(Theme.text(14))
                        .foregroundStyle(Theme.inkSoft)
                    DoubleRule()
                }
                .padding(.leading, Theme.marginWidth + Theme.square)
                content
            }
            .padding(.vertical, Theme.square * 1.5)
            .padding(.trailing, Theme.square)
            .background(ScrollProbe(scroller: scroller))
        }
        .background(Paper())
        // Sonst springt Tab nach dem letzten Eintrag mitten in die Seite statt zur Suche.
        .focusSection()
        .onKeyPress(keys: Set(PageScroller.steps.keys)) { scroller.scroll($0.key) }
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
        let end = max(0, page.frame.height - clip.bounds.height)
        let y = min(max(0, clip.bounds.minY + step(clip.bounds.height)), end)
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

/// Uhrzeit und Quelle stehen am Rand, der Eintrag rechts davon.
struct EntryRow: View {
    let entry: Entry
    let edit: (Entry) -> Void
    @FocusState private var isFocused: Bool
    @FocusState private var isButtonFocused: Bool
    @StateObject private var scroller = PageScroller()

    var body: some View {
        HStack(alignment: .top, spacing: Theme.square * 1.5) {
            VStack(alignment: .trailing, spacing: 6) {
                Text(entry.createdAt.timeTitle)
                    .font(Theme.bold())
                    .foregroundStyle(Theme.ink)
                    .accessibilityLabel("\(entry.createdAt.timeTitle) Uhr")
                Text(entry.source.title)
                    .font(Theme.text(12))
                    .foregroundStyle(Theme.inkSoft)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay {
                        RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.inkSoft, lineWidth: 1)
                    }
                    .accessibilityLabel("Quelle: \(entry.source.title)")
            }
            .frame(width: Theme.marginWidth - Theme.square, alignment: .trailing)

            VStack(alignment: .leading, spacing: Theme.square / 2) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.square / 2) {
                    Text(entry.projectTitle)
                        .font(Theme.bold(16))
                        .accessibilityLabel("Projekt: \(entry.projectTitle)")
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button("Bearbeiten") { edit(entry) }
                        .buttonStyle(.plain)
                        .font(Theme.text(13))
                        .underline()
                        .foregroundStyle(Theme.pen)
                        .focused($isButtonFocused)
                        .accessibilityLabel("Eintrag zu \(entry.projectTitle) bearbeiten")
                }
                Text(entry.summary)
                    .font(Theme.text())
                    .lineSpacing(5)
                    .textSelection(.enabled)
                if !entry.openLines.isEmpty { openItems }
                if entry.isEditedByHand && entry.source != .manual {
                    Text("Von Hand geändert")
                        .font(Theme.text(12))
                        .foregroundStyle(Theme.inkSoft)
                }
            }
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Eintrag, \(entry.createdAt.timeTitle) Uhr, \(entry.projectTitle)")
        .accessibilityAction(named: "Bearbeiten") { edit(entry) }
        .contentShape(.rect)
        .background(ScrollProbe(scroller: scroller))
        .focusable()
        .focused($isFocused)
        .onChange(of: isFocused) { if isFocused { scroller.reveal() } }
        .onChange(of: isButtonFocused) { if isButtonFocused { scroller.reveal() } }
        .modifier(FocusFrame(isFocused: isFocused))
        .padding(.leading, Theme.square / 2)
        .onKeyPress(.return) {
            edit(entry)
            return .handled
        }
    }

    private var openItems: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Noch offen")
                .font(Theme.bold(13))
                .foregroundStyle(Theme.red)
            ForEach(Array(entry.openLines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Rectangle()
                        .strokeBorder(Theme.red, lineWidth: 1.5)
                        .frame(width: 11, height: 11)
                        .accessibilityHidden(true)
                    Text(line).font(Theme.text()).lineSpacing(5).textSelection(.enabled)
                }
            }
        }
    }
}
