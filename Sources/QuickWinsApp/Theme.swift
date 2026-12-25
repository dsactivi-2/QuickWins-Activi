import AppKit
import SwiftUI

/// Farben, Schriften und Abstände der App. Dieselben Farbwerte stehen in
/// `Sources/QuickWinsServer/Dashboard/notizbuch.css`, `scripts/test_design.py` vergleicht beide.
enum Theme {
    static let paper = Color(light: 0xFBFCFE, dark: 0x1D222B)
    static let grid = Color(light: 0xE1E8F1, dark: 0x29303C)
    static let ink = Color(light: 0x1B2130, dark: 0xE9E7DF)
    static let inkSoft = Color(light: 0x4F586B, dark: 0xB0B7C5)
    static let pen = Color(light: 0x22409A, dark: 0xA9BDFF)
    static let red = Color(light: 0xB4232C, dark: 0xFF9C95)
    static let cover = Color(light: 0x20232B, dark: 0x0E1015)
    static let coverInk = Color(light: 0xF3F2EE, dark: 0xE9E7DF)
    static let coverSoft = Color(light: 0xB9BDC8, dark: 0xA5ABB8)
    static let coverRed = Color(light: 0xC22F38, dark: 0x9E2830)

    /// Ein Karo. Alle Abstände sind Vielfache davon oder die Hälfte.
    static let square: CGFloat = 20
    static let marginWidth: CGFloat = 140

    /// PostScript-Namen der mitgelieferten Schriften.
    enum Face: String, CaseIterable {
        case handwriting = "PlaywriteDEGrund-Regular"
        case text = "AtkinsonHyperlegibleNext-Regular"
        case bold = "AtkinsonHyperlegibleNext-Bold"
    }

    static func handwriting(_ size: CGFloat) -> Font {
        .custom(Face.handwriting.rawValue, size: size)
    }

    static func text(_ size: CGFloat = 15) -> Font {
        .custom(Face.text.rawValue, size: size)
    }

    static func bold(_ size: CGFloat = 15) -> Font {
        .custom(Face.bold.rawValue, size: size)
    }

    /// Macht die mitgelieferten Schriften in diesem Prozess bekannt.
    static func registerFonts() {
        let urls = Bundle.module.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? []
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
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

/// Kariertes Papier mit rotem Rand.
struct Paper: View {
    var showsMargin = true

    var body: some View {
        Canvas { context, size in
            var lines = Path()
            for x in stride(from: Theme.square, to: size.width, by: Theme.square) {
                lines.move(to: CGPoint(x: x, y: 0))
                lines.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: Theme.square, to: size.height, by: Theme.square) {
                lines.move(to: CGPoint(x: 0, y: y))
                lines.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(lines, with: .color(Theme.grid), lineWidth: 1)
            if showsMargin {
                var margin = Path()
                margin.move(to: CGPoint(x: Theme.marginWidth, y: 0))
                margin.addLine(to: CGPoint(x: Theme.marginWidth, y: size.height))
                context.stroke(margin, with: .color(Theme.red), lineWidth: 1.5)
            }
        }
        .background(Theme.paper)
        .accessibilityHidden(true)
    }
}

/// Buchdeckel mit roten Ecken auf der Außenseite.
struct Cover: View {
    var body: some View {
        Canvas { context, size in
            let corner = Theme.square * 2
            for (y, inner) in [(0, corner), (size.height, size.height - corner)] {
                var triangle = Path()
                triangle.move(to: CGPoint(x: size.width - corner, y: y))
                triangle.addLine(to: CGPoint(x: size.width, y: y))
                triangle.addLine(to: CGPoint(x: size.width, y: inner))
                context.fill(triangle, with: .color(Theme.coverRed))
            }
        }
        .background(Theme.cover)
        .accessibilityHidden(true)
    }
}

/// Mit dem Lineal gezogener Doppelstrich unter Überschriften.
struct DoubleRule: View {
    var body: some View {
        VStack(spacing: 3) {
            Rectangle().frame(height: 1.5)
            Rectangle().frame(height: 1.5)
        }
        .foregroundStyle(Theme.red)
        .accessibilityHidden(true)
    }
}

struct InkButtonStyle: ButtonStyle {
    var isPrimary = false
    var color = Theme.pen
    var background = Theme.paper

    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration, style: self)
    }

    private struct Label: View {
        let configuration: Configuration
        let style: InkButtonStyle
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .font(Theme.bold(14))
                .foregroundStyle(style.isPrimary ? style.background : style.color)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    style.isPrimary ? style.color : style.background, in: .rect(cornerRadius: 3)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 3).strokeBorder(style.color, lineWidth: 1.5)
                }
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
                .contentShape(.rect)
                .modifier(FocusFrame(isFocused: isFocused, color: style.color))
        }
    }
}

/// Einheitlicher, deutlich sichtbarer Fokus.
struct FocusFrame: ViewModifier {
    var isFocused: Bool
    var color = Theme.pen

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(color, lineWidth: 2.5)
                    .padding(-5)
                    .opacity(isFocused ? 1 : 0)
            }
            .focusEffectDisabled()
    }
}
