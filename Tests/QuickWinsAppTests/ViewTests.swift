import AppKit
import QuickWinsCore
import SwiftUI
import Testing

@testable import QuickWinsApp

@MainActor @Test func schriftenSindMitgeliefert() {
    Theme.registerFonts()
    for name in [
        "PlaywriteDEGrund-Regular", "AtkinsonHyperlegibleNext-Regular",
        "AtkinsonHyperlegibleNext-Bold",
    ] {
        #expect(NSFont(name: name, size: 12) != nil, "\(name) fehlt")
    }
}
