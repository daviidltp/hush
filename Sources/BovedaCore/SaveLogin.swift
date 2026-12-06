import Foundation
import KDBXKit

/// Guardar desde el navegador lo que escribes al entrar o registrarte en una web.
/// Decide si Hush ya lo tiene, si hay que actualizar la contraseña de una entrada o si es una cuenta nueva.
public enum SaveLogin {
    public enum Decision: Equatable {
        /// Ya está en Hush con esa contraseña: no se pregunta nada.
        case known
        /// Hay entradas de esa web que encajan, con otra contraseña: se ofrece actualizar (la primera,
        /// la última que cambiaste; si hay varias, eliges).
        case update([UUID])
        /// Cuenta nueva.
        case new
    }

    /// Entradas de inicio de sesión de esa web (sin mirar la papelera) que corresponden a lo que has escrito.
    /// En un formulario de cambio de contraseña manda la contraseña actual (las webs no suelen pedir el usuario);
    /// si no encaja ninguna, o no es un cambio, las de ese usuario. La más reciente primero.
    /// `related`: también las de webs asociadas (live.com para una cuenta de microsoft.com).
    public static func candidates(page: String, user: String, previous: String = "", related: Bool = false, in vault: Vault) -> [KDBX.Entry] {
        let site = vault.root.allEntries(excluding: vault.excludedFromBrowsing).filter { entry in
            entry.kind == .login && BrowserMatch.matches(page: page, entry: entry, related: related, resolve: { vault.resolve($0) })
        }
        let password = { (entry: KDBX.Entry) in vault.resolve(entry.string(FieldKey.password)) }
        var found = previous.isEmpty ? [] : site.filter { password($0) == previous }
        if found.isEmpty { found = site.filter { vault.resolve($0.userName).caseInsensitiveCompare(user) == .orderedSame } }
        return found.sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
    }

    public static func decide(page: String, user: String, password: String, previous: String = "", related: Bool = false, in vault: Vault) -> Decision {
        let found = candidates(page: page, user: user, previous: previous, related: related, in: vault)
        if found.contains(where: { vault.resolve($0.string(FieldKey.password)) == password }) { return .known }
        return found.isEmpty ? .new : .update(found.map(\.uuid))
    }

    /// Título propuesto: el dominio de la web («accounts.google.com» → «google.com»).
    public static func defaultTitle(for page: String) -> String {
        guard let host = BrowserMatch.host(of: page) else { return "" }
        return BrowserMatch.site(of: host)
    }

    /// Web que se guarda: la dirección de la página sin ruta ni parámetros («https://github.com»).
    public static func defaultURL(for page: String) -> String {
        guard let address = BrowserMatch.address(of: page) else { return "" }
        let host = address.host.hasPrefix("www.") ? String(address.host.dropFirst(4)) : address.host
        return "\(address.scheme)://\(host)"
    }

    /// La web que escribes en el panel tiene que ser del mismo sitio que la página: una página no puede
    /// guardar (ni hacerte guardar) contraseñas a nombre de otra web.
    public static func sameSite(_ web: String, page: String) -> Bool {
        BrowserMatch.matches(page: page, entryURL: web)
    }

    /// Clave con la que se recuerda «No preguntar en esta web»: el dominio registrable
    /// («accounts.google.com» → «google.com»). Nil si la dirección no es una web.
    public static func siteKey(for page: String) -> String? {
        BrowserMatch.host(of: page).map(BrowserMatch.site(of:))
    }

    /// Añade una web a la lista de «No preguntar» (sin repetir y ordenada).
    public static func adding(_ site: String, to list: [String]) -> [String] {
        Array(Set(list + [site])).sorted()
    }

    /// Entrada nueva lista para añadir a la base.
    public static func makeEntry(title: String, user: String, password: String, url: String, notes: String) -> KDBX.Entry {
        var entry = KDBX.Entry.make(title: title)
        entry.set(FieldKey.userName, user)
        entry.set(FieldKey.password, password, protected: true)
        entry.set(FieldKey.url, url)
        entry.set(FieldKey.notes, notes)
        return entry
    }
}
