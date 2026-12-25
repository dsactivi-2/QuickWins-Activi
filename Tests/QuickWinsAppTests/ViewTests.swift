import AppKit
import QuickWinsCore
import SwiftUI
import Testing

@testable import QuickWinsApp

@MainActor @Test func schriftenSindMitgeliefert() {
    Theme.registerFonts()
    for face in Theme.Face.allCases {
        #expect(NSFont(name: face.rawValue, size: 12) != nil, "\(face.rawValue) fehlt")
    }
}
