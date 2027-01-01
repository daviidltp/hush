import Foundation
import JavaScriptCore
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
        #expect(!BrowseFill.probeScript().contains("const arg"))
    }

    // MARK: Ardia

    let ardia = BrowseFill.Driver(tab: "tab-myd5kmg35cb9-4")

    @Test func ardiaTabsAreTheirLongIds() {
        #expect(ardia == .ardia(tab: "tab-myd5kmg35cb9-4"))
        for tab in ["324324993", "work-mail", "t3", "tab-login-2", "tab-myd5kmg35cb9", "tab-myd5kmg35cb9-4\")//"] {
            #expect(BrowseFill.Driver(tab: tab) == .browse)
        }
    }

    @Test func readsArdiaAnswers() {
        let output = "ardia: aviso\n{\"success\":true,\"data\":{\"value\":{\"hush\":{\"frames\":[{\"path\":[0],\"id\":\"AB\",\"url\":\"https://a.com/\",\"origin\":\"https://a.com\",\"user\":true,\"password\":false}]}},\"logs\":[]},\"error\":null}\n"
        #expect(BrowseFill.frames(in: BrowseFill.result(in: output, from: ardia) ?? [:])
            == [BrowseFill.Frame(path: [0], url: "https://a.com/", origin: "https://a.com", user: true, id: "AB")])
        #expect(BrowseFill.result(in: output) == nil)
        let error = #"{"success":false,"data":{"line":2},"error":"line 2: Ardia has no tab tab-x (private windows are left out) (in call 1, `tab`)\ncalls before it stopped","code":"tab_not_found"}"#
        #expect(BrowseFill.result(in: error, from: ardia) == nil)
        #expect(BrowseFill.errorLine(in: error, from: ardia) == "Ardia has no tab tab-x (private windows are left out)")
    }

    /// Ejecuta un script con una Ardia de mentira que tiene esos marcos. Devuelve su respuesta y en qué marcos escribió.
    func run(_ script: String, _ frames: String) throws -> (answer: [String: Any], written: [String]) {
        let context = try #require(JSContext())
        context.setObject(script, forKeyedSubscript: "code" as NSString)
        context.evaluateScript("""
        let answer = null;
        const written = [], picked = [];
        const evaluate = (f) => async (fn, root, arg) => {
          if (!fn.length) return String(fn).includes("innerWidth") ? !f.hidden : f.origin;
          if (!arg) return { url: f.origin + "/x", origin: f.origin, user: true, password: !!f.password };
          if (f.origin !== arg.origin) return { error: "changed" };
          written.push(f.id);
          return { filled: ["password"] };
        };
        const page = { frames: async () => picked.join() === "tab tab-myd5kmg35cb9-4" ? \(frames).map((f) => ({ ...f, evaluate: evaluate(f) })) : [] };
        const browse = async (...args) => { picked.push(args.join(" ")); };
        new (Object.getPrototypeOf(async function () {}).constructor)("page", "browse", "sleep", code)(page, browse, () => new Promise(() => {}))
          .then((value) => { answer = value.hush; }, (error) => { answer = { thrown: String(error) }; });
        """)
        #expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
        return (context.evaluateScript("answer")?.toDictionary() as? [String: Any] ?? [:], context.evaluateScript("written")?.toArray() as? [String] ?? [])
    }

    @Test func ardiaLooksAtVisibleFramesAndFillsTheChosenOne() throws {
        let top = #"{ id: "T", main: true, parent: null, origin: "https://appstoreconnect.apple.com" }"#
        let hidden = #"{ id: "H", parent: "T", hidden: true, password: true, origin: "https://idmsa.apple.com" }"#
        let inHidden = #"{ id: "I", parent: "H", password: true, origin: "https://idmsa.apple.com" }"#
        let login = #"{ id: "L", parent: "T", password: true, origin: "https://idmsa.apple.com" }"#
        let found = BrowseFill.frames(in: try run(BrowseFill.probeScript(ardia), "[\(top), \(hidden), \(inHidden), \(login)]").answer)
        #expect(found.map(\.id) == ["T", "L"] && found.map(\.path) == [[], [1]])
        guard case let .fill(frame, topOrigin) = BrowseFill.choose(found, matches: matches) else { Issue.record("sin marco"); return }

        let script = BrowseFill.fillScript(ardia, frame: frame, topOrigin: topOrigin, user: "ana@x.com", password: "secreta")
        // Se rellena el marco elegido aunque cambie de sitio; si ya no está, o la pestaña es de otra web, nada.
        let moved = try run(script, "[\(top), \(login), \(hidden)]")
        #expect(moved.answer["filled"] as? [String] == ["password"] && moved.written == ["L"])
        for frames in ["[\(top), \(hidden)]", "[\(top.replacing("appstoreconnect.apple.com", with: "evil.net")), \(login)]",
                       "[\(top), \(login.replacing("idmsa.apple.com", with: "evil.net"))]"] {
            let changed = try run(script, frames)
            #expect(changed.answer["error"] as? String == "changed" && changed.written.isEmpty)
        }
    }
}
