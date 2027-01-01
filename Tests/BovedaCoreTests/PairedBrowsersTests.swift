import Foundation
import Testing
@testable import BovedaCore

@Suite struct PairedBrowsersTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let day: TimeInterval = 24 * 60 * 60

    @Test func forgetsOnlyTheBrowsersUnusedForThirtyDays() {
        var browsers = PairedBrowsers()
        browsers.add("old", name: "Helium", now: start)
        browsers.add("used", name: "Zen", now: start)
        browsers.markUsed("used", now: start + 10 * day)
        browsers.removeUnused(now: start + 30 * day - 1)
        #expect(browsers.names == ["old": "Helium", "used": "Zen"])
        browsers.removeUnused(now: start + 30 * day)
        #expect(browsers.names == ["used": "Zen"])
        #expect(browsers.lastUsed == ["used": start + 10 * day])
    }

    @Test func browsersPairedBeforeDatesExistedGetThirtyDaysFromNow() {
        var browsers = PairedBrowsers(names: ["a": "Ardia"])
        browsers.removeUnused(now: start)
        #expect(browsers.names == ["a": "Ardia"])
        browsers.removeUnused(now: start + 29 * day)
        #expect(browsers.names == ["a": "Ardia"])
        browsers.removeUnused(now: start + 30 * day)
        #expect(browsers == PairedBrowsers())
    }

    @Test func aDateInTheFutureDoesNotKeepABrowserForever() {
        var browsers = PairedBrowsers(names: ["a": "Ardia"], lastUsed: ["a": start + 1000 * day])
        browsers.removeUnused(now: start)
        #expect(browsers.lastUsed["a"] == start)
    }

    @Test func useIsSavedOncePerMinuteAndNeverPairsABrowser() {
        var browsers = PairedBrowsers()
        browsers.add("a", name: "Ardia", now: start)
        browsers.markUsed("a", now: start + 59)
        #expect(browsers.lastUsed["a"] == start)
        browsers.markUsed("a", now: start + 60)
        #expect(browsers.lastUsed["a"] == start + 60)
        browsers.markUsed("unknown", now: start)
        #expect(browsers.names.count == 1 && browsers.lastUsed.count == 1)
    }
}
