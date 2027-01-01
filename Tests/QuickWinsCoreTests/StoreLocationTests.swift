import Foundation
import Testing

@testable import QuickWinsCore

@Suite struct StoreLocationTests {
    private let home = FileManager.default.homeDirectoryForCurrentUser.path

    @Test func environmentVariableWins() throws {
        let url = try Store.defaultURL(
            environment: ["QUICKWINS_DB": "/tmp/a b/mein.sqlite", "XDG_DATA_HOME": "/daten"])
        #expect(url.path == "/tmp/a b/mein.sqlite")
    }

    @Test func tildeIsExpanded() throws {
        let url = try Store.defaultURL(environment: ["QUICKWINS_DB": "~/privat/mein.sqlite"])
        #expect(url.path == home + "/privat/mein.sqlite")
    }

    @Test(arguments: [[:], ["QUICKWINS_DB": ""], ["XDG_DATA_HOME": "relativ"]])
    func fallsBackToSystemLocation(environment: [String: String]) throws {
        #if os(macOS)
            let folder = home + "/Library/Application Support"
        #else
            let folder = home + "/.local/share"
        #endif
        let url = try Store.defaultURL(environment: environment)
        #expect(url.path == folder + "/quickwins-activi/tagebuch.sqlite")
    }

    #if os(Linux)
        @Test func absoluteDataHomeIsUsed() throws {
            let url = try Store.defaultURL(environment: ["XDG_DATA_HOME": "/daten"])
            #expect(url.path == "/daten/quickwins-activi/tagebuch.sqlite")
        }
    #endif
}
