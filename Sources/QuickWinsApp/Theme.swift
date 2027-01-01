import AppKit
import SwiftUI

/// Farben, Schriften und Maße der App. Dieselben Farbwerte stehen in
/// `Sources/QuickWinsServer/Dashboard/tagebuch.css`, `scripts/test_design.py` vergleicht beide.
enum Theme {
    static let page = Color(light: 0xFFFFFF, dark: 0x1C1C1C)
    static let side = Color(light: 0xF7F7F7, dark: 0x171717)
    static let selected = Color(light: 0xE9E9E9, dark: 0x2B2B2B)
    static let title = Color(light: 0x1B1B1B, dark: 0xF2F2F2)
    static let ink = Color(light: 0x333333, dark: 0xD6D6D6)
    static let soft = Color(light: 0x666666, dark: 0xA3A3A3)
    static let line = Color(light: 0xE6E6E6, dark: 0x333333)
    static let field = Color(light: 0x8A8A8A, dark: 0x777777)
    static let accent = Color(light: 0x082959, dark: 0xC3D3EA)
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x141414)

    /// Grundmaß für Abstände und für die Schritte beim Blättern.
    static let square: CGFloat = 20
    /// Seitlicher Abstand der Einträge.
    static let edge: CGFloat = 34
    /// Bis zu dieser Fensterbreite steht „Noch offen“ unter den Einträgen.
    static let narrowWidth: CGFloat = 900

    /// PostScript-Namen der mitgelieferten Schriften.
    enum Face: String, CaseIterable {
        case text = "Figtree-Regular"
        case bold = "Figtree-SemiBold"
    }

    static func text(_ size: CGFloat = 16) -> Font {
        .custom(Face.text.rawValue, size: size)
    }

    static func bold(_ size: CGFloat = 16) -> Font {
        .custom(Face.bold.rawValue, size: size)
    }

    /// Macht die mitgelieferten Schriften in diesem Prozess bekannt.
    static func registerFonts() {
        // `Bundle.module` sucht neben `Contents` oder im Bauordner, nicht in `Contents/Resources`.
        let packaged = Bundle.main.url(
            forResource: "quickwins-activi_QuickWinsApp", withExtension: "bundle")
        let bundle = packaged.flatMap(Bundle.init(url:)) ?? Bundle.module
        let urls = bundle.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? []
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
        // Ohne die Schrift nimmt SwiftUI still eine andere. `scripts/app_bauen.py` achtet auf die Zeile.
        let names = urls.flatMap {
            CTFontManagerCreateFontDescriptorsFromURL($0 as CFURL) as? [NSFontDescriptor] ?? []
        }.map(\.postscriptName)
        for face in Face.allCases where !names.contains(face.rawValue) {
            FileHandle.standardError.write(Data("Schrift fehlt: \(face.rawValue)\n".utf8))
        }
    }
}

extension Color {
    /// Folgt dem Erscheinungsbild des Systems.
    init(light: Int, dark: Int) {
        self.init(
            nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                let hex = isDark ? dark : light
                return NSColor(
                    srgbRed: CGFloat(hex >> 16 & 0xFF) / 255,
                    green: CGFloat(hex >> 8 & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255,
                    alpha: 1
                )
            })
    }
}

/// Das Activi-„A“ aus zwei Balken.
struct Mark: Shape {
    static let size = CGSize(width: 218, height: 200)
    static let bars: [[CGPoint]] = [
        [
            CGPoint(x: 109, y: 0), CGPoint(x: 132.3, y: 42.8), CGPoint(x: 49.9, y: 193.9),
            CGPoint(x: 0, y: 200),
        ],
        [
            CGPoint(x: 135.7, y: 49), CGPoint(x: 218, y: 200), CGPoint(x: 168.1, y: 193.9),
            CGPoint(x: 112.4, y: 91.7),
        ],
    ]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for bar in Self.bars {
            path.addLines(bar)
            path.closeSubpath()
        }
        let scale = rect.width / Self.size.width
        return path.applying(
            CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: scale, y: scale))
    }

    /// Zierde in der Akzentfarbe, für VoiceOver verborgen.
    static func logo(width: CGFloat) -> some View {
        Mark()
            .fill(Theme.accent)
            .frame(width: width, height: width * size.height / size.width)
            .accessibilityHidden(true)
    }
}

/// Feine Trennlinie, waagerecht oder mit `width: 1` senkrecht.
struct Line: View {
    var width: CGFloat?

    var body: some View {
        Theme.line
            .frame(width: width, height: width == nil ? 1 : nil)
            .accessibilityHidden(true)
    }
}

struct PlainButton: ButtonStyle {
    var isPrimary = false

    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration, isPrimary: isPrimary)
    }

    private struct Label: View {
        let configuration: Configuration
        let isPrimary: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .font(Theme.bold(15))
                .foregroundStyle(isPrimary ? Theme.onAccent : Theme.accent)
                .padding(.horizontal, 18)
                .frame(minHeight: 40)
                .background(isPrimary ? Theme.accent : Theme.page, in: .rect(cornerRadius: 9))
                .overlay {
                    if !isPrimary {
                        RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line, lineWidth: 1.5)
                    }
                }
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
                .contentShape(.rect)
                .modifier(FocusFrame(isFocused: isFocused))
        }
    }
}

/// Einheitlicher, deutlich sichtbarer Fokus.
struct FocusFrame: ViewModifier {
    var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Theme.accent, lineWidth: 2.5)
                    .padding(-5)
                    .opacity(isFocused ? 1 : 0)
            }
            .focusEffectDisabled()
    }
}
