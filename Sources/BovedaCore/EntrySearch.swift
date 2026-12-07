import Foundation
import KDBXKit

/// Búsqueda por relevancia del iPhone: primero lo que empieza por el texto en el título o la web, luego
/// el usuario y al final lo que solo aparece en notas, etiquetas o campos de tarjeta e identidad.
/// Nunca mira la contraseña ni los campos protegidos (número de tarjeta, CVV, PIN, DNI…).
public enum EntrySearch {
    /// Entradas que encajan con `query`, de más a menos relevante. A igualdad, favoritos y luego por nombre.
    public static func rank(_ entries: [KDBX.Entry], query: String, resolve: (String) -> String = { $0 }) -> [KDBX.Entry] {
        let terms = normalize(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return [] }
        return entries
            .compactMap { entry in score(entry, terms: terms, resolve: resolve).map { (entry, $0) } }
            .sorted { a, b in
                if a.1 != b.1 { return a.1 > b.1 }
                if a.0.isFavorite != b.0.isFavorite { return a.0.isFavorite }
                return a.0.title.localizedStandardCompare(b.0.title) == .orderedAscending
            }
            .map(\.0)
    }

    /// Puntos de una entrada: la suma de lo que puntúa cada palabra. Si alguna palabra no aparece, no encaja.
    static func score(_ entry: KDBX.Entry, terms: [String], resolve: (String) -> String) -> Int? {
        let title = normalize(resolve(entry.title))
        let host = normalize(Self.host(of: resolve(entry.url)))
        let url = normalize(resolve(entry.url))
        let user = normalize(resolve(entry.userName))
        let notes = normalize(resolve(entry.notes))
        let tags = entry.tags.map(normalize)
        let fields = entry.customFields
            .filter { !entry.isProtected($0.key) }
            .map { normalize(resolve($0.value.revealedString)) }

        var total = 0
        for term in terms {
            var best = 0
            if title == term { best = 100 }
            else if title.hasPrefix(term) { best = 90 }
            else if words(title).contains(where: { $0.hasPrefix(term) }) { best = 80 }
            else if host.hasPrefix(term) || words(host).contains(where: { $0.hasPrefix(term) }) { best = 75 }
            else if title.contains(term) { best = 60 }
            else if user.hasPrefix(term) { best = 50 }
            else if host.contains(term) || url.contains(term) { best = 45 }
            else if user.contains(term) { best = 40 }
            else if tags.contains(where: { $0.hasPrefix(term) }) { best = 35 }
            else if fields.contains(where: { $0.hasPrefix(term) || words($0).contains { $0.hasPrefix(term) } }) { best = 30 }
            else if fields.contains(where: { $0.contains(term) }) || tags.contains(where: { $0.contains(term) }) { best = 20 }
            else if notes.contains(term) { best = 10 }
            guard best > 0 else { return nil }
            total += best
        }
        return total
    }

    /// Minúsculas y sin tildes, para que «cafe» encuentre «Café».
    static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func words(_ text: String) -> [Substring] {
        text.split { !$0.isLetter && !$0.isNumber }
    }

    /// Dominio sin «www.», o el texto tal cual si no es una dirección.
    private static func host(of url: String) -> String {
        let raw = url.trimmingCharacters(in: .whitespaces)
        let host = URL(string: raw.contains("://") ? raw : "https://" + raw)?.host() ?? raw
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
