import Foundation
import JavaScriptCore
import KDBXKit
import Testing
@testable import BovedaCore

@Suite struct CardFillTests {
    static let forms = try! String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appending(path: "../../Extension/src/forms.js").standardized, encoding: .utf8)
    let shop = "https://pago.tienda.com"

    func frame(_ path: [Int], _ origin: String, _ card: [String] = []) -> BrowseFill.Frame {
        BrowseFill.Frame(path: path, url: origin + "/x", origin: origin, card: card)
    }

    func card(number: String = "4242 4242 4242 4242", holder: String = "Ana García") -> KDBX.Entry {
        var entry = KDBX.Entry.make(title: "Prueba")
        entry.setKind(.card)
        entry.set(CardField.holder, holder)
        entry.set(CardField.number, number, protected: true)
        entry.set(CardField.expiry, "12/34")
        entry.set(CardField.cvv, "987", protected: true)
        entry.set(CardField.pin, "5678", protected: true)
        return entry
    }

    func plan(_ frames: [BrowseFill.Frame]) throws -> CardFill.Plan {
        guard case let .fill(plan) = CardFill.choose(frames) else { throw CocoaError(.featureUnsupported) }
        return plan
    }

    @Test func sameGatewaysAsTheExtension() throws {
        let context = try #require(JSContext())
        context.evaluateScript(Self.forms)
        #expect(context.evaluateScript("__hushForms.PAYMENT_HOSTS")?.toArray() as? [String] == CardFill.paymentHosts)
    }

    @Test func plainFormAndSplitGatewayFrames() throws {
        let all = ["cc-name", "cc-number", "cc-exp", "cc-csc"]
        let plain = try plan([frame([], shop, all)])
        #expect(plain.targets.map(\.fields) == [all] && plain.gateways.isEmpty)
        // Stripe con cada campo en su iframe, y el titular en la página.
        let stripe = "https://js.stripe.com"
        let split = try plan([frame([], shop, ["cc-name"]), frame([0], stripe, ["cc-number"]), frame([1], stripe, ["cc-exp"]), frame([2], stripe, ["cc-csc"]),
                              frame([3], stripe, ["cc-number", "cc-exp", "cc-csc"])])
        #expect(split.targets.map(\.frame.path) == [[0], [], [1], [2]] && split.gateways == ["stripe.com"])
        #expect(try plan([frame([], shop), frame([0], "https://iframe.tienda.com", all)]).gateways.isEmpty)
    }

    /// Mes y año en iframes distintos (Braintree): se rellenan los dos.
    @Test func splitExpiryFillsBothParts() throws {
        let gateway = "https://assets.braintreegateway.com"
        let split = try plan([frame([], shop), frame([0], gateway, ["cc-number"]), frame([1], gateway, ["cc-exp-month"]), frame([2], gateway, ["cc-exp-year"])])
        #expect(split.targets.map(\.fields) == [["cc-number"], ["cc-exp-month"], ["cc-exp-year"]])
    }

    /// Tras aprobar «con el formulario de Stripe», el número no puede acabar en la propia web.
    @Test func approvalCoversWhereTheNumberGoes() throws {
        let stripe = "https://js.stripe.com"
        let approved = try plan([frame([], shop, ["cc-name"]), frame([0], stripe, ["cc-number", "cc-csc"]), frame([1], stripe, ["cc-exp"])])
        let swapped = try plan([frame([], shop, ["cc-name", "cc-number", "cc-csc"]), frame([1], stripe, ["cc-exp"])])
        #expect(approved.gateways == ["stripe.com"] && swapped.gateways.isEmpty)
        #expect(approved.sameDestination(as: approved) && !swapped.sameDestination(as: approved))
    }

    @Test func refusesOtherFramesAndPlainHTTP() {
        let all = ["cc-number", "cc-exp", "cc-csc"], stripe = "https://js.stripe.com", evil = "https://evil.net"
        #expect(CardFill.choose([frame([], "http://tienda.com", all)]) == .refuse("insecure-page"))
        // Una página local o un marco aislado: su origen es «null».
        #expect(CardFill.choose([frame([], "null", all)]) == .refuse("insecure-page"))
        #expect(CardFill.choose([frame([], shop), frame([0], evil, all)]) == .refuse("wrong-card-frame-evil.net"))
        #expect(CardFill.choose([frame([], shop), frame([0], "http://js.stripe.com", all)]) == .refuse("wrong-card-frame-js.stripe.com"))
        #expect(CardFill.choose([frame([], shop), frame([0], "https://js.stripe.com.evil.net", all)]) == .refuse("wrong-card-frame-js.stripe.com.evil.net"))
        // Un Stripe dentro de un anuncio cobra para el anuncio, no para la web del aviso.
        #expect(CardFill.choose([frame([], shop), frame([0], evil), frame([0, 0], stripe, all)]) == .refuse("wrong-card-frame-js.stripe.com"))
        #expect(CardFill.choose([frame([], shop, ["cc-csc"])]) == .refuse("card-field-missing"))
    }

    @Test func neverResolvesReferencesNorUsesThePIN() throws {
        guard case let .ready(values) = CardFill.values(for: card()) else { Issue.record("sin datos"); return }
        #expect(values["cc-number"] == "4242424242424242" && values["cc-csc"] == "987" && !values.values.contains("5678"))
        #expect(CardFill.values(for: card(holder: "{REF:P@T:Banco}")) == .refuse("card-reference"))
        #expect(CardFill.values(for: card(number: "4242")) == .refuse("card-incomplete"))
    }

    @Test func eachFrameGetsOnlyItsData() throws {
        guard case let .ready(values) = CardFill.values(for: card()) else { Issue.record("sin datos"); return }
        let stripe = "https://js.stripe.com"
        let split = try plan([frame([], shop), frame([0], stripe, ["cc-number"]), frame([1], stripe, ["cc-exp"]), frame([2], stripe, ["cc-csc"])])
        let script = CardFill.fillScript(plan: split, values: values, forms: Self.forms)
        let line = try #require(script.split(separator: "\n").first { $0.hasPrefix("const arg = ") })
        let json = try #require(JSONSerialization.jsonObject(with: Data(line.dropFirst(12).dropLast(1).utf8)) as? [String: Any])
        let sent = try #require(json["targets"] as? [[String: Any]]).map { $0["values"] as? [String: String] }
        #expect(sent == [["cc-number": "4242424242424242"], ["cc-exp-month": "12", "cc-exp-year": "2034"], ["cc-csc": "987"]])
        #expect(!CardFill.probeScript(forms: Self.forms).contains("4242424242424242"))
        // Los dos scripts, y los de las contraseñas, son JavaScript válido, para browse y para Ardia.
        let context = try #require(JSContext())
        let login = BrowseFill.Frame(path: [0], url: stripe, origin: stripe, password: true)
        let ardia = BrowseFill.Driver.ardia(tab: "tab-myd5kmg35cb9-4")
        let scripts = [BrowseFill.Driver.browse, ardia].flatMap { driver in
            [CardFill.fillScript(driver, plan: split, values: values, forms: Self.forms), CardFill.probeScript(driver, forms: Self.forms),
             BrowseFill.probeScript(driver), BrowseFill.fillScript(driver, frame: login, topOrigin: shop, user: "a", password: "b")]
        }
        for code in scripts {
            context.exception = nil
            context.setObject(code, forKeyedSubscript: "code" as NSString)
            context.evaluateScript("new (Object.getPrototypeOf(async function () {}).constructor)('page', code)")
            #expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
        }
    }

    /// Lo que conteste el navegador no llega al agente: podría ser el propio número.
    @Test func onlyKnownFieldNamesComeBack() {
        #expect(CardFill.filled(in: ["filled": ["cc-exp-year", "4242424242424242", "cc-number"]]) == ["number", "expiry"])
    }

    @Test func thePromptShowsTheRealSite() {
        #expect(CardFill.displaySite(of: "https://www.tienda.com") == "tienda.com")
        #expect(CardFill.displaySite(of: "https://paypal.com.evil.net:8443") == "evil.net:8443 (paypal.com.evil.net)")
        #expect(CardFill.displayCard(card()) == "Prueba, Visa ••4242")
    }
}
