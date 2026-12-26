import Foundation
import KDBXKit

/// `hush_fill` con una tarjeta: rellena un formulario de pago en una pestaña de `browse`, como `BrowseFill` con las
/// contraseñas. Una tarjeta no tiene web guardada, así que en lugar de comparar con ella se exige:
///
/// 1. La pestaña va por https, y Touch ID enseña en cada uso su dominio real y qué tarjeta es (lo pide `AgentBridge`).
/// 2. El formulario está en la propia página, en un iframe de la misma web o en el de una pasarela conocida
///    (`paymentHosts`), y todos los marcos que lo contienen también. Un anuncio incrustado nunca recibe nada.
/// 3. A cada marco solo le llegan los datos que pide (con Stripe, el CVV va solo al iframe del CVV). El PIN, nunca.
/// 4. Lo que contesta el navegador no se reenvía al agente: solo los nombres de los campos, de una lista cerrada.
public enum CardFill {
    /// Pasarelas cuyos iframes se reconocen. La misma lista que la extensión (forms.js); un test comprueba que coinciden.
    static let paymentHosts = ["stripe.com", "stripecdn.com", "adyen.com", "adyenpayments.com", "braintreegateway.com", "braintree-api.com",
                               "checkout.com", "redsys.es", "paypal.com", "squareup.com", "squarecdn.com", "mollie.com", "recurly.com", "worldpay.com", "klarna.com"]

    // MARK: Datos de la tarjeta

    public enum Values: Equatable, Sendable {
        case ready([String: String])
        /// «card-reference» (algún dato es una referencia a otra entrada) o «card-incomplete» (sin un número válido).
        case refuse(String)
    }

    /// Lo que se puede escribir. Las referencias ({REF:…}) no se resuelven: con ellas, una «tarjeta» creada por un agente
    /// podría llevar la contraseña de otra cuenta a cualquier web.
    public static func values(for entry: KDBX.Entry) -> Values {
        guard ![CardField.holder, CardField.number, CardField.expiry, CardField.cvv].contains(where: { FieldReference.contains(entry.string($0)) })
        else { return .refuse("card-reference") }
        var values = FormFill.card(entry)
        guard (12...19).contains(values["cc-number"]?.count ?? 0) else { return .refuse("card-incomplete") }
        if let code = values["cc-csc"], !(3...4).contains(code.count) || !code.allSatisfy({ $0.isASCII && $0.isNumber }) { values["cc-csc"] = nil }
        return .ready(values)
    }

    // MARK: Dónde se escribe

    public struct Target: Equatable, Sendable {
        public let frame: BrowseFill.Frame
        /// Campos que se rellenan en ese marco, con los nombres de `autocomplete`.
        public let fields: [String]
        /// Orígenes de los marcos que lo contienen, del más cercano a la pestaña.
        let ancestors: [String]
    }

    public struct Plan: Equatable, Sendable {
        public let targets: [Target]
        public let topOrigin: String
        /// Dominios de la pasarela, para el aviso. Vacío si el número o el CVV se escriben en la propia web.
        public let gateways: [String]

        /// Si es el mismo sitio que se aprobó con Touch ID: la misma pestaña, y el número y el CVV a los mismos orígenes.
        public func sameDestination(as other: Plan) -> Bool { topOrigin == other.topOrigin && secretOrigins == other.secretOrigins }

        var secretOrigins: [String: String] {
            var origins: [String: String] = [:]
            for target in targets { for field in target.fields where ["cc-number", "cc-csc"].contains(field) { origins[field] = target.frame.origin } }
            return origins
        }
    }

    public enum Choice: Equatable, Sendable {
        case fill(Plan)
        case refuse(String)
    }

    static func isPaymentHost(_ host: String) -> Bool {
        paymentHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Host de un origen https. Una página local o un marco aislado tienen de origen «null», que no es una web.
    private static func secureHost(_ origin: String) -> String? {
        origin.lowercased().hasPrefix("https://") ? BrowserMatch.address(of: origin)?.host : nil
    }

    /// Elige los marcos: el del número y, si le faltan datos (cada campo en su iframe), los demás que los pidan.
    public static func choose(_ frames: [BrowseFill.Frame]) -> Choice {
        guard let top = frames.first(where: { $0.path.isEmpty }) else { return .refuse("no-page") }
        guard let page = secureHost(top.origin) else { return .refuse("insecure-page") }
        let site = BrowserMatch.site(of: page)
        func allowed(_ url: String) -> Bool {
            guard let host = secureHost(url) else { return false }
            return isPaymentHost(host) || BrowserMatch.site(of: host) == site
        }
        /// El marco y todos los que lo contienen.
        func trusted(_ frame: BrowseFill.Frame) -> Bool {
            frame.path.indices.allSatisfy { end in frames.first { $0.path == Array(frame.path[...end]) }.map { allowed($0.origin) } ?? false }
        }
        let ordered = frames.filter { !$0.card.isEmpty && trusted($0) }.enumerated()
            .sorted { ($0.element.path.count, $0.offset) < ($1.element.path.count, $1.offset) }.map(\.element)
        guard let main = ordered.first(where: { $0.card.contains("cc-number") }) else {
            if let other = frames.first(where: { $0.card.contains("cc-number") }) { return .refuse("wrong-card-frame-\(BrowseFill.host(of: other.origin))") }
            return .refuse("card-field-missing")
        }
        var covered: Set<String> = []
        var targets: [Target] = []
        for frame in [main] + ordered.filter({ $0 != main }) {
            let fields = frame.card.filter { groups[$0] != nil && covered.isDisjoint(with: parts($0)) }
            guard !fields.isEmpty else { continue }
            covered.formUnion(fields.flatMap(parts))
            let ancestors = frame.path.indices.reversed().compactMap { end in frames.first { $0.path == Array(frame.path[..<end]) }?.origin }
            targets.append(Target(frame: frame, fields: fields, ancestors: ancestors))
        }
        let plan = Plan(targets: targets, topOrigin: top.origin, gateways: [])
        let sites = Set(plan.secretOrigins.values.compactMap(secureHost).map(BrowserMatch.site(of:)))
        return .fill(Plan(targets: targets, topOrigin: top.origin, gateways: sites.contains(site) ? [] : sites.sorted()))
    }

    /// Lo que cubre un campo: «MM/AA» cubre mes y año, que también pueden ir cada uno en su iframe (Braintree). Igual el nombre.
    private static func parts(_ field: String) -> [String] {
        switch field {
        case "cc-exp": ["cc-exp-month", "cc-exp-year"]
        case "cc-name": ["cc-given-name", "cc-family-name"]
        default: [field]
        }
    }

    /// Dato que pide cada campo: mes, año y «MM/AA» son la caducidad.
    private static let groups = ["cc-number": "number", "cc-csc": "cvv", "cc-type": "type", "cc-exp": "expiry", "cc-exp-month": "expiry",
                                 "cc-exp-year": "expiry", "cc-name": "holder", "cc-given-name": "holder", "cc-family-name": "holder"]

    /// Los datos que necesita un marco y ninguno más.
    static func needed(_ fields: [String], from values: [String: String]) -> [String: String] {
        var keys: Set<String> = []
        for field in fields {
            switch groups[field] {
            case "expiry": keys.formUnion(["cc-exp-month", "cc-exp-year"])
            case "holder": keys.insert("cc-name")
            default: keys.insert(field)
            }
        }
        return values.filter { keys.contains($0.key) }
    }

    /// Nombres de lo rellenado para el agente. Solo pasan los campos conocidos, con nombres nuestros:
    /// nada de lo que conteste el navegador se reenvía tal cual.
    public static func filled(in result: [String: Any]) -> [String] {
        let known: Set<String> = Set((result["filled"] as? [Any] ?? []).compactMap { $0 as? String }.compactMap { groups[$0] })
        return ["number", "expiry", "cvv", "holder"].filter(known.contains)
    }

    // MARK: Lo que se enseña en Touch ID

    /// La web, con el dominio registrable delante: «evil.net (paypal.com.evil.net)» no se confunde con PayPal.
    public static func displaySite(of origin: String) -> String {
        guard let host = BrowserMatch.address(of: origin)?.host else { return "?" }
        let site = BrowserMatch.site(of: host)
        let port = URLComponents(string: origin)?.port.map { ":\($0)" } ?? ""
        if host == site || host == "www." + site { return site + port }
        return host.count <= 60 ? "\(site)\(port) (\(host))" : site + port
    }

    /// «Visa del banco, Visa ••4242».
    public static func displayCard(_ entry: KDBX.Entry) -> String {
        let summary = AgentAccess.cardSummary(entry)
        let number = [summary.brand?.name, summary.last4.map { "••" + $0 }].compactMap { $0 }.joined(separator: " ")
        return [AgentAccess.promptText(AgentAccess.safeTitle(entry.title), limit: 40) ?? "", number].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    // MARK: Scripts

    /// Función que corre dentro de cada marco. Sin `arg` dice qué campos de tarjeta tiene; con `arg` los rellena, si el
    /// marco sigue en `arg.origin` y dentro de los mismos marcos. `forms` es el forms.js de la extensión, que reconoce los campos.
    /// El número y el CVV quedan tapados con puntos, para que no salgan en una captura de pantalla del agente.
    static func inPage(_ forms: String) -> String {
        #"""
        (root, arg) => {
          const module = { exports: {} };
          \#(forms)
          ;
          const forms = module.exports;
          const visible = (el) => {
            if (!el.isConnected || el.disabled || el.readOnly) return false;
            const rect = el.getBoundingClientRect();
            if (rect.width < 20 || rect.height < 10) return false;
            const style = getComputedStyle(el);
            return style.visibility !== "hidden" && style.display !== "none" && style.opacity !== "0";
          };
          const describe = (el) => {
            const labels = [...(el.labels || [])].map((label) => label.textContent);
            const labelledBy = (el.getAttribute("aria-labelledby") || "").split(/\s+/).filter(Boolean)
              .map((id) => el.getRootNode().getElementById?.(id)?.textContent);
            const d = {
              tag: el.tagName.toLowerCase(),
              type: el instanceof HTMLSelectElement ? "select" : (el.getAttribute("type") || "text"),
              autocomplete: el.getAttribute("autocomplete") || "",
              name: el.name || "", id: el.id || "", placeholder: el.placeholder || "",
              label: [...labels, ...labelledBy, el.title].filter(Boolean).join(" ").slice(0, 200),
              aria: el.getAttribute("aria-label") || "",
              maxLength: el.maxLength > 0 ? el.maxLength : 0,
            };
            // Muchas webs piden el CVV en un campo de contraseña.
            const text = forms.normalize([d.autocomplete, d.name, d.id, d.placeholder, d.label, d.aria].join(" "));
            if (d.type.toLowerCase() === "password" && /\b(cc csc|cvv2?|cvc2?|csc|cvn)\b|security code|codigo de seguridad/.test(text)) d.type = "text";
            return d;
          };
          const scopes = new Map();
          let gateway = window !== window.top && forms.isPaymentHost(location.hostname);
          const walk = (node) => {
            for (const el of node.querySelectorAll("*")) {
              if ((el instanceof HTMLInputElement || el instanceof HTMLSelectElement) && visible(el)) {
                const scope = el.form || el.getRootNode();
                scopes.set(scope, [...(scopes.get(scope) || []), el]);
              } else if (el instanceof HTMLIFrameElement) {
                try { gateway = gateway || forms.isPaymentHost(new URL(el.src).hostname); } catch {}
              }
              if (el.shadowRoot) walk(el.shadowRoot);
            }
          };
          walk(document);
          // El formulario del número; si aquí no está (cada campo en su iframe), el primero con algún dato de la tarjeta.
          const found = [...scopes.values()].map((list) => {
            const kinds = forms.classifyScope(list.map(describe), { cardContext: gateway });
            return list.map((el, i) => ({ el, field: kinds[i]?.kind === "card" ? kinds[i].field : null })).filter((item) => item.field);
          }).filter((items) => items.length);
          const items = found.find((list) => list.some((item) => item.field === "cc-number")) || found[0] || [];
          if (!arg) return { url: location.href, origin: location.origin, card: [...new Set(items.map((item) => item.field))] };
          if (location.origin !== arg.origin || Array.from(location.ancestorOrigins).join() !== arg.ancestors.join()) return { error: "changed" };
          const filled = [];
          for (const { el, field } of items) {
            if (!arg.fields.includes(field) || !el.isConnected) continue;
            const select = el instanceof HTMLSelectElement;
            const value = select
              ? forms.optionFor(field, arg.values, [...el.options].map((o) => ({ value: o.value, text: o.textContent })))
              : forms.valueFor(field, arg.values, describe(el));
            if (value == null || value === "") continue;
            if (!select) el.focus({ preventScroll: true });
            if (field === "cc-number" || field === "cc-csc") el.style.setProperty("-webkit-text-security", "disc", "important");
            Object.getOwnPropertyDescriptor((select ? HTMLSelectElement : HTMLInputElement).prototype, "value").set.call(el, value);
            el.dispatchEvent(new Event("input", { bubbles: true }));
            el.dispatchEvent(new Event("change", { bubbles: true }));
            if (el.value) filled.push(field);
          }
          return { filled };
        }
        """#
    }

    /// Mira qué marcos piden una tarjeta. No lleva ningún dato de ella.
    public static func probeScript(forms: String) -> String { BrowseFill.walkScript(inPage(forms)) }

    /// Rellena los marcos elegidos, cada uno con lo suyo. Si uno ha cambiado, para ahí.
    public static func fillScript(_ plan: Plan, values: [String: String], forms: String) -> String {
        let targets: [[String: Any]] = plan.targets.map {
            ["path": $0.frame.path, "origin": $0.frame.origin, "ancestors": $0.ancestors, "fields": $0.fields, "values": needed($0.fields, from: values)]
        }
        let json = (try? JSONSerialization.data(withJSONObject: ["top": plan.topOrigin, "targets": targets], options: [.sortedKeys]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "null"
        return #"""
        const inPage = \#(inPage(forms));
        const arg = \#(json);
        const filled = [];
        for (const target of arg.targets) {
          try {
            const top = await page.locator(":root").evaluate(() => location.origin, null, { timeout: 3000 });
            if (top !== arg.top) return { hush: { filled, error: "changed" } };
            let scope = page;
            for (const i of target.path) scope = scope.frameLocator(`iframe >> nth=${i}`);
            const result = await scope.locator(":root").evaluate(inPage, { origin: target.origin, ancestors: target.ancestors, fields: target.fields, values: target.values }, { timeout: 5000 });
            if (result && Array.isArray(result.filled)) filled.push(...result.filled.filter((field) => target.fields.includes(field)));
            else return { hush: { filled, error: "changed" } };
          } catch (error) {
            return { hush: { filled, error: "fill-failed" } };
          }
        }
        return { hush: { filled } };
        """#
    }
}
