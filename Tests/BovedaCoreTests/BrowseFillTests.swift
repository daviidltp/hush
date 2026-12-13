import Foundation
import Testing
@testable import BovedaCore

@Suite struct BrowseFillTests {
    let entry = "https://appstoreconnect.apple.com"
    func matches(_ page: String) -> Bool { BrowserMatch.matches(page: page, entryURL: entry) }

    func frame(_ path: [Int], _ url: String, user: Bool = false, password: Bool = false) -> BrowseFill.Frame {
        BrowseFill.Frame(path: path, url: url, origin: URLComponents(string: url).map { "\($0.scheme!)://\($0.host!)" } ?? "", user: user, password: password)
    }

    @Test func fillsTheLoginIframeOfTheSameSite() {
        let login = frame([0], "https://idmsa.apple.com/appleauth/auth/signin?widgetKey=x", user: true, password: true)
        let frames = [frame([], "https://appstoreconnect.apple.com/login"), frame([1], "https://ads.example.com", user: true), login]
        #expect(BrowseFill.choose(frames, matches: matches) == .fill(login, topOrigin: "https://appstoreconnect.apple.com"))
    }

    @Test func prefersPasswordThenTheShallowestFrame() {
        let top = frame([], "https://appstoreconnect.apple.com/login", user: true)
        let deep = frame([0, 0], "https://idmsa.apple.com/x", password: true)
        #expect(BrowseFill.choose([top, deep], matches: matches) == .fill(deep, topOrigin: "https://appstoreconnect.apple.com"))
        let shallow = frame([0], "https://idmsa.apple.com/y", user: true)
        #expect(BrowseFill.choose([shallow, frame([], "https://appstoreconnect.apple.com/login", user: true)], matches: matches)
            == .fill(frame([], "https://appstoreconnect.apple.com/login", user: true), topOrigin: "https://appstoreconnect.apple.com"))
    }

    @Test func refusesOtherSites() {
        // La pestaña es de otra web: nada, aunque haya un formulario.
        #expect(BrowseFill.choose([frame([], "https://evil-apple.com/login", user: true, password: true)], matches: matches)
            == .refuse("wrong-site-evil-apple.com"))
        // La pestaña es de la web, pero el formulario está en un iframe de otra.
        #expect(BrowseFill.choose([frame([], "https://appstoreconnect.apple.com"), frame([0], "https://phish.io/login", password: true)], matches: matches)
            == .refuse("wrong-frame-phish.io"))
        // Una web de Apple incrustada en otra no vale: la pestaña tiene que ser de la web.
        #expect(BrowseFill.choose([frame([], "https://phish.io"), frame([0], "https://idmsa.apple.com", password: true)], matches: matches)
            == .refuse("wrong-site-phish.io"))
        // Lo guardado para https no se escribe en http.
        #expect(BrowseFill.choose([frame([], "http://appstoreconnect.apple.com", password: true)], matches: matches)
            == .refuse("wrong-site-appstoreconnect.apple.com"))
        #expect(BrowseFill.choose([frame([], "https://appstoreconnect.apple.com/apps")], matches: matches) == .refuse("no-field"))
        #expect(BrowseFill.choose([], matches: matches) == .refuse("no-page"))
    }

    @Test func readsOnlyTheScriptResult() {
        let output = "tab: 12\n\n{\"hush\":{\"frames\":[{\"path\":[0],\"url\":\"https://a.com/\",\"origin\":\"https://a.com\",\"user\":true,\"password\":false}]}}\n\nConsole:\nruido\n"
        let frames = BrowseFill.frames(in: BrowseFill.result(in: output) ?? [:])
        #expect(frames == [BrowseFill.Frame(path: [0], url: "https://a.com/", origin: "https://a.com", user: true, password: false)])
        #expect(BrowseFill.result(in: "tab: 12\n\nError: boom") == nil)
        #expect(BrowseFill.errorLine(in: "tab: 12\n\nError: boom\n    at x") == "boom")
        #expect(BrowseFill.errorLine(in: "Tab 9 isn't a browse tab: …") == "Tab 9 isn't a browse tab: …")
    }

    @Test func tabsAreIdsNotOptions() {
        #expect(BrowseFill.isValidTab("324324993"))
        #expect(BrowseFill.isValidTab("work-mail"))
        #expect(!BrowseFill.isValidTab("--code"))
        #expect(!BrowseFill.isValidTab(""))
        #expect(!BrowseFill.isValidTab("a b"))
        #expect(!BrowseFill.isValidTab("ñ"))
    }

    @Test func fillScriptCarriesTheValuesAsJSON() throws {
        let password = "a\"b\\c'd`${x}</script>\u{2028}"
        let script = BrowseFill.fillScript(frame: frame([0, 2], "https://idmsa.apple.com/x", password: true),
                                           topOrigin: "https://appstoreconnect.apple.com", user: "ana@x.com", password: password)
        let line = try #require(script.split(separator: "\n").first { $0.hasPrefix("const arg = ") })
        let json = try #require(JSONSerialization.jsonObject(with: Data(line.dropFirst(12).dropLast(1).utf8)) as? [String: Any])
        #expect(json["password"] as? String == password)
        #expect(json["path"] as? [Int] == [0, 2])
        #expect(json["origin"] as? String == "https://idmsa.apple.com")
        #expect(json["top"] as? String == "https://appstoreconnect.apple.com")
        // El script de mirar no lleva nada de la entrada.
        #expect(!BrowseFill.probeScript.contains("const arg"))
    }
}
