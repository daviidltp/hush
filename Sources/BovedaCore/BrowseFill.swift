import Foundation

/// `hush_fill` sin extensión: Hush rellena el inicio de sesión en la pestaña que maneja un agente, con `browse` o con la
/// orden de Ardia (`Driver`), ejecutando él mismo un script en ella. Aquí están los dos scripts y cómo se lee su salida;
/// quien lanza la orden es `AgentPage`.
///
/// 1. `probeScript` (sin secretos) recorre la página y sus iframes y dice, de cada marco, su dirección y si tiene
///    campo de usuario o de contraseña. Hush elige el marco con `choose`: la pestaña y el marco tienen que ser de una
///    web guardada en la entrada (las mismas reglas que la extensión, `BrowserMatch`).
/// 2. `fillScript` escribe usuario y contraseña en ese marco, pero antes vuelve a comprobar, dentro de la página, que la
///    pestaña y el marco siguen en el mismo origen. Si algo falla devuelve solo un código: `browse` reenvía el mensaje de
///    cualquier error y su relay lo apunta en el log, así que este script nunca deja escapar uno.
///
/// La contraseña llega a la orden por la entrada estándar: ni en los argumentos (lista de procesos) ni en un archivo.
/// Lo que contesta nunca se reenvía al agente: Hush solo lee el objeto `{"hush": …}`.
public enum BrowseFill {
    /// Con qué se maneja la pestaña. Los dos ejecutan JavaScript en un mundo aislado de la página, con otra API.
    public enum Driver: Equatable, Sendable {
        case browse
        /// Identificador «tab-…» de la pestaña en Ardia.
        case ardia(tab: String)

        /// «tab-myd5kmg35cb9-4» es de Ardia; todo lo demás, de `browse` (su número o un nombre elegido).
        public init(tab: String) {
            self = tab.wholeMatch(of: #/tab-(?=[a-z]*[0-9])[a-z0-9]{10,}-[a-z0-9]+/#) != nil ? .ardia(tab: tab) : .browse
        }

        /// `run(frame, fn, arg, timeout)`: ejecuta `fn(root, arg)` dentro de un marco. Ardia busca el marco por su
        /// identificador; si ya no está, es que la página ha cambiado.
        var prelude: String {
            switch self {
            case .browse: #"""
                const run = (frame, fn, arg, timeout) => {
                  let scope = page;
                  for (const i of frame.path) scope = scope.frameLocator(`iframe >> nth=${i}`);
                  return scope.locator(":root").evaluate(fn, arg, { timeout });
                };
                """#
            case let .ardia(tab): #"""
                const within = (ms, work) => Promise.race([work, sleep(ms).then(() => { throw new Error("The page did not answer"); })]);
                let picked = false;
                const list = async () => {
                  if (!picked) await browse("tab", "\#(tab)");
                  picked = true;
                  return await page.frames();
                };
                const run = async (frame, fn, arg, timeout) => {
                  const found = (await list()).find((item) => frame.path.length ? item.id === frame.id : item.main);
                  return found ? await within(timeout, found.evaluate(fn, null, arg)) : { error: "changed" };
                };
                """#
            }
        }
    }

    public struct Frame: Equatable, Sendable {
        /// Posición del marco: [] es la página; [0, 2] es el tercer iframe del primer iframe.
        public let path: [Int]
        public let url: String
        public let origin: String
        public let user: Bool
        public let password: Bool
        /// Campos de tarjeta (nombres de `autocomplete`), solo con el script de `CardFill`.
        public let card: [String]
        /// Identificador del marco en el navegador (solo Ardia).
        public let id: String?

        public init(path: [Int], url: String, origin: String, user: Bool = false, password: Bool = false, card: [String] = [], id: String? = nil) {
            self.path = path; self.url = url; self.origin = origin; self.user = user; self.password = password; self.card = card; self.id = id
        }

        public var hasLoginField: Bool { user || password }
    }

    public enum Choice: Equatable, Sendable {
        /// Dónde rellenar: el marco y el origen que tenía la pestaña al mirarla.
        case fill(Frame, topOrigin: String)
        /// Código de error para el agente («wrong-site-<host>», «wrong-frame-<host>», «no-field»).
        case refuse(String)
    }

    /// Tab de `browse` (su número o un nombre elegido, «work-mail») o de Ardia («tab-…»). Nunca empieza por «-», para que no pase por opción.
    public static func isValidTab(_ tab: String) -> Bool {
        guard (1...64).contains(tab.count), !tab.hasPrefix("-") else { return false }
        return tab.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || "._-".unicodeScalars.contains($0) }
    }

    /// Elige el marco donde rellenar. `matches` dice si una dirección es de una web guardada en la entrada.
    /// La pestaña tiene que ser de esa web, y el marco también (un iframe de otra web nunca se rellena).
    /// Entre los válidos, primero uno con contraseña y, a igualdad, el menos anidado.
    public static func choose(_ frames: [Frame], matches: (String) -> Bool) -> Choice {
        guard let top = frames.first(where: { $0.path.isEmpty }) else { return .refuse("no-page") }
        guard matches(top.url) else { return .refuse("wrong-site-\(host(of: top.url))") }
        let candidates = frames.filter(\.hasLoginField)
        let good = candidates.filter { matches($0.url) }.sorted { a, b in
            a.password != b.password ? a.password : a.path.count < b.path.count
        }
        if let frame = good.first { return .fill(frame, topOrigin: top.origin) }
        if let other = candidates.first { return .refuse("wrong-frame-\(host(of: other.url))") }
        return .refuse("no-field")
    }

    /// El objeto que devolvió el script (`{"hush": …}`), sin nada más de la salida de la orden.
    /// `browse` lo escribe tal cual en su línea; Ardia, dentro de `{"success":true,"data":{"value":…}}`.
    public static func result(in output: String, from driver: Driver = .browse) -> [String: Any]? {
        switch driver {
        case .browse: object(in: output, startingWith: "{\"hush\":")?["hush"] as? [String: Any]
        case .ardia: ((object(in: output, startingWith: "{\"success\":")?["data"] as? [String: Any])?["value"] as? [String: Any])?["hush"] as? [String: Any]
        }
    }

    private static func object(in output: String, startingWith prefix: String) -> [String: Any]? {
        output.split(separator: "\n").lazy.filter { $0.hasPrefix(prefix) }
            .compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }.first
    }

    /// Los marcos que encontró `probeScript`.
    public static func frames(in result: [String: Any]) -> [Frame] {
        (result["frames"] as? [[String: Any]] ?? []).compactMap { item in
            guard let path = item["path"] as? [Int], let url = item["url"] as? String, let origin = item["origin"] as? String else { return nil }
            return Frame(path: path, url: url, origin: origin, user: item["user"] as? Bool ?? false, password: item["password"] as? Bool ?? false,
                         card: item["card"] as? [String] ?? [], id: item["id"] as? String)
        }
    }

    /// Host de una dirección, para los mensajes (nunca la ruta ni la consulta, que pueden llevar datos).
    public static func host(of url: String) -> String {
        URLComponents(string: url)?.host ?? "?"
    }

    /// Primera línea de un error al mirar la pestaña (aquí aún no hay ningún secreto), recortada.
    public static func errorLine(in output: String, from driver: Driver = .browse) -> String {
        var output = output
        if driver != .browse, let message = object(in: output, startingWith: "{\"success\":")?["error"] as? String {
            // «line 2: Ardia has no tab … (in call 1, `tab`)»: el agente no ha escrito ese script.
            output = message.replacing(#/^line \d+: /#, with: "").replacing(#/ \(in call \d+, [^)]*\)/#, with: "")
        }
        let lines = output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let line = lines.first { !$0.isEmpty && !$0.hasPrefix("tab:") } ?? "no answer"
        let clean = line.hasPrefix("Error: ") ? String(line.dropFirst(7)) : line
        return String(clean.prefix(200))
    }

    // MARK: Scripts

    /// Función que corre dentro de cada marco. Sin `arg` solo describe el marco; con
    /// `arg` rellena, pero solo si el marco sigue en `arg.origin`. Busca los campos como la extensión (content.js):
    /// la primera contraseña visible y el campo de texto anterior de su formulario o, si no hay contraseña, el primer
    /// campo de usuario (inicio de sesión en dos pasos, como el de Apple). Nunca devuelve lo que hay escrito.
    static let inPage = #"""
    (root, arg) => {
      const USER_HINT = /user|email|e-mail|mail|login|log-in|signin|sign-in|account|usuario|correo|identifier|nif|dni|cuenta|phone|tel[eé]fono|m[oó]vil/i;
      const NOT_LOGIN = /search|buscar|query|coupon|cupon|captcha|otp|totp|one-time|code|codigo|código|newsletter|subscribe|suscri/i;
      const visible = (el) => {
        if (!el.isConnected || el.disabled || el.readOnly) return false;
        const rect = el.getBoundingClientRect();
        if (rect.width < 30 || rect.height < 12) return false;
        const style = getComputedStyle(el);
        return style.visibility !== "hidden" && style.display !== "none" && style.opacity !== "0";
      };
      const textType = (el) => ["text", "email", "tel", ""].includes((el.getAttribute("type") || "text").toLowerCase());
      const auto = (el) => (el.getAttribute("autocomplete") || "").toLowerCase();
      const hints = (el) => {
        const labels = [...(el.labels || [])].map((label) => label.textContent);
        const labelledBy = (el.getAttribute("aria-labelledby") || "").split(/\s+/).filter(Boolean)
          .map((id) => el.getRootNode().getElementById?.(id)?.textContent);
        return [el.name, el.id, el.placeholder, el.title, el.getAttribute("aria-label"), auto(el), ...labels, ...labelledBy]
          .join(" ").slice(0, 400);
      };
      const isPassword = (el) => el.type === "password";
      const isUsername = (el) => {
        if (!textType(el)) return false;
        const a = auto(el);
        if (a.includes("one-time-code")) return false;
        if (a.includes("username") || a.includes("webauthn")) return true;
        const text = hints(el);
        if (NOT_LOGIN.test(text)) return false;
        return a.includes("email") || el.type === "email" || el.inputMode === "email" || USER_HINT.test(text);
      };
      const inputs = [];
      const walk = (node) => {
        for (const el of node.querySelectorAll("*")) {
          if (el instanceof HTMLInputElement && visible(el)) inputs.push(el);
          if (el.shadowRoot) walk(el.shadowRoot);
        }
      };
      walk(document);
      const password = inputs.find(isPassword) || null;
      let user = null;
      if (password) {
        const scope = password.form ? inputs.filter((el) => el.form === password.form) : inputs;
        for (let i = scope.indexOf(password) - 1; i >= 0; i--) {
          const el = scope[i];
          if (!isPassword(el) && textType(el) && !NOT_LOGIN.test(hints(el))) { user = el; break; }
        }
      } else {
        user = inputs.find(isUsername) || null;
      }
      if (!arg) return { url: location.href, origin: location.origin, user: !!user, password: !!password };
      if (location.origin !== arg.origin) return { error: "changed" };
      const set = (el, value) => {
        el.focus({ preventScroll: true });
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set.call(el, value);
        el.dispatchEvent(new Event("input", { bubbles: true }));
        el.dispatchEvent(new Event("change", { bubbles: true }));
      };
      const filled = [];
      if (user && arg.user) { set(user, arg.user); filled.push("username"); }
      if (password && arg.password) { set(password, arg.password); filled.push("password"); }
      if (password || user) (password || user).focus({ preventScroll: true });
      return filled.length ? { filled } : { error: "no-field" };
    }
    """#

    /// Mira la página y sus iframes. No lleva ningún secreto.
    public static func probeScript(_ driver: Driver = .browse) -> String { walkScript(inPage, driver) }

    /// Recorre la página y sus iframes a la vista (hasta 3 niveles y 25 marcos) y describe cada uno con `inPage`.
    static func walkScript(_ inPage: String, _ driver: Driver) -> String {
        switch driver {
        case .browse: #"""
            const inPage = \#(inPage);
            const frames = [];
            const queue = [[]];
            while (queue.length && frames.length < 25) {
              const path = queue.shift();
              let scope = page;
              for (const i of path) scope = scope.frameLocator(`iframe >> nth=${i}`);
              try {
                const info = await scope.locator(":root").evaluate(inPage, null, { timeout: 3000 });
                frames.push({ ...info, path });
                if (path.length < 3) {
                  // Las pasarelas meten muchos iframes ocultos: esos no se miran.
                  const shown = await scope.locator("iframe").evaluateAll((els) => els.map((el) => {
                    const rect = el.getBoundingClientRect();
                    return rect.width >= 20 && rect.height >= 10;
                  }));
                  shown.slice(0, 40).forEach((ok, i) => { if (ok) queue.push([...path, i]); });
                }
              } catch (error) {
                if (!path.length) throw error;
              }
            }
            return { hush: { frames } };
            """#
        // Ardia da todos los marcos de una vez, con su padre. El tamaño de un iframe se mide desde dentro.
        case .ardia: #"""
            const inPage = \#(inPage);
            \#(driver.prelude)
            const all = await list();
            const frames = [];
            const look = async (item) => {
              try {
                const shown = await within(3000, item.frame.evaluate(() => innerWidth >= 20 && innerHeight >= 10));
                if (!shown && item.path.length) return null;
                return { ...(await within(3000, item.frame.evaluate(inPage, null, null))), path: item.path, id: item.frame.id };
              } catch (error) {
                if (!item.path.length) throw error;
                return null;
              }
            };
            let level = all.filter((frame) => frame.main).map((frame) => ({ frame, path: [] }));
            while (level.length && frames.length < 25) {
              const found = (await Promise.all(level.map(look))).filter(Boolean).slice(0, 25 - frames.length);
              frames.push(...found);
              level = found.filter(({ path }) => path.length < 3).flatMap(({ id, path }) =>
                all.filter((frame) => frame.parent === id).slice(0, 40).map((frame, i) => ({ frame, path: [...path, i] })));
            }
            return { hush: { frames } };
            """#
        }
    }

    /// Rellena el marco elegido. Comprueba de nuevo, dentro de la página, que la pestaña y el marco siguen en el mismo
    /// origen; si no, devuelve «changed» y Hush vuelve a mirar. Cualquier error se convierte en un código sin mensaje.
    public static func fillScript(_ driver: Driver = .browse, frame: Frame, topOrigin: String, user: String, password: String) -> String {
        let values: [String: Any] = ["path": frame.path, "id": frame.id ?? "", "origin": frame.origin, "top": topOrigin, "user": user, "password": password]
        let json = (try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "null"
        return #"""
        const inPage = \#(inPage);
        const arg = \#(json);
        \#(driver.prelude)
        try {
          const top = await run({ path: [] }, () => location.origin, null, 3000);
          if (top !== arg.top) return { hush: { error: "changed" } };
          const result = await run(arg, inPage, { origin: arg.origin, user: arg.user, password: arg.password }, 3000);
          if (result && Array.isArray(result.filled)) return { hush: { filled: result.filled } };
          return { hush: { error: result && result.error === "changed" ? "changed" : "no-field" } };
        } catch (error) {
          return { hush: { error: "fill-failed" } };
        }
        """#
    }
}
