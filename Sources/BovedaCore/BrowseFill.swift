import Foundation

/// `hush_fill` sin extensión: Hush rellena el inicio de sesión en una pestaña de `browse` (la herramienta con la que los
/// agentes manejan el navegador) ejecutando él mismo `browse execute --tab <tab>`. Aquí están los dos scripts y cómo se
/// lee su salida; quien lanza `browse` es `AgentBridge`.
///
/// 1. `probeScript` (sin secretos) recorre la página y sus iframes y dice, de cada marco, su dirección y si tiene
///    campo de usuario o de contraseña. Hush elige el marco con `choose`: la pestaña y el marco tienen que ser de una
///    web guardada en la entrada (las mismas reglas que la extensión, `BrowserMatch`).
/// 2. `fillScript` escribe usuario y contraseña en ese marco, pero antes vuelve a comprobar, dentro de la página, que la
///    pestaña y el marco siguen en el mismo origen. Si algo falla devuelve solo un código: `browse` reenvía el mensaje de
///    cualquier error y su relay lo apunta en el log, así que este script nunca deja escapar uno.
///
/// La contraseña llega a `browse` por la entrada estándar (`--file -`): ni en los argumentos (lista de procesos) ni
/// en un archivo. Lo que `browse` contesta nunca se reenvía al agente: Hush solo lee el objeto `{"hush": …}`.
public enum BrowseFill {
    public struct Frame: Equatable, Sendable {
        /// Posición del marco: [] es la página; [0, 2] es el tercer iframe del primer iframe.
        public let path: [Int]
        public let url: String
        public let origin: String
        public let user: Bool
        public let password: Bool
        /// Campos de tarjeta (nombres de `autocomplete`), solo con el script de `CardFill`.
        public let card: [String]

        public init(path: [Int], url: String, origin: String, user: Bool = false, password: Bool = false, card: [String] = []) {
            self.path = path; self.url = url; self.origin = origin; self.user = user; self.password = password; self.card = card
        }

        public var hasLoginField: Bool { user || password }
    }

    public enum Choice: Equatable, Sendable {
        /// Dónde rellenar: el marco y el origen que tenía la pestaña al mirarla.
        case fill(Frame, topOrigin: String)
        /// Código de error para el agente («wrong-site-<host>», «wrong-frame-<host>», «no-field»).
        case refuse(String)
    }

    /// Tab de `browse`: su número o un nombre elegido («work-mail»). Nunca empieza por «-», para que no pase por opción.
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

    /// El objeto que devolvió el script (`{"hush": …}`), sin nada más de la salida de `browse`.
    public static func result(in output: String) -> [String: Any]? {
        for line in output.split(separator: "\n") where line.hasPrefix("{\"hush\":") {
            if let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
               let hush = object["hush"] as? [String: Any] { return hush }
        }
        return nil
    }

    /// Los marcos que encontró `probeScript`.
    public static func frames(in result: [String: Any]) -> [Frame] {
        (result["frames"] as? [[String: Any]] ?? []).compactMap { item in
            guard let path = item["path"] as? [Int], let url = item["url"] as? String, let origin = item["origin"] as? String else { return nil }
            return Frame(path: path, url: url, origin: origin, user: item["user"] as? Bool ?? false, password: item["password"] as? Bool ?? false,
                         card: item["card"] as? [String] ?? [])
        }
    }

    /// Host de una dirección, para los mensajes (nunca la ruta ni la consulta, que pueden llevar datos).
    public static func host(of url: String) -> String {
        URLComponents(string: url)?.host ?? "?"
    }

    /// Primera línea de un error de `browse` al mirar la pestaña (aquí aún no hay ningún secreto), recortada.
    public static func errorLine(in output: String) -> String {
        let lines = output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let line = lines.first { !$0.isEmpty && !$0.hasPrefix("tab:") } ?? "no answer"
        let clean = line.hasPrefix("Error: ") ? String(line.dropFirst(7)) : line
        return String(clean.prefix(200))
    }

    // MARK: Scripts

    /// Función que corre dentro de cada marco (con `locator(":root").evaluate`). Sin `arg` solo describe el marco; con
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
    public static let probeScript = walkScript(inPage)

    /// Recorre la página y sus iframes a la vista (hasta 3 niveles y 25 marcos) y describe cada uno con `inPage`.
    static func walkScript(_ inPage: String) -> String {
        #"""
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
    }

    /// Rellena el marco elegido. Comprueba de nuevo, dentro de la página, que la pestaña y el marco siguen en el mismo
    /// origen; si no, devuelve «changed» y Hush vuelve a mirar. Cualquier error se convierte en un código sin mensaje.
    public static func fillScript(frame: Frame, topOrigin: String, user: String, password: String) -> String {
        let values: [String: Any] = ["path": frame.path, "origin": frame.origin, "top": topOrigin, "user": user, "password": password]
        let json = (try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "null"
        return #"""
        const inPage = \#(inPage);
        const arg = \#(json);
        try {
          const top = await page.locator(":root").evaluate(() => location.origin, null, { timeout: 3000 });
          if (top !== arg.top) return { hush: { error: "changed" } };
          let scope = page;
          for (const i of arg.path) scope = scope.frameLocator(`iframe >> nth=${i}`);
          const result = await scope.locator(":root").evaluate(inPage, { origin: arg.origin, user: arg.user, password: arg.password }, { timeout: 3000 });
          if (result && Array.isArray(result.filled)) return { hush: { filled: result.filled } };
          return { hush: { error: result && result.error === "changed" ? "changed" : "no-field" } };
        } catch (error) {
          return { hush: { error: "fill-failed" } };
        }
        """#
    }
}
