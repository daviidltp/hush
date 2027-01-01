import Foundation

/// Navegadores emparejados con Hush y cuándo se usó cada uno por última vez.
/// Los que llevan 30 días sin usarse se olvidan: para volver a entrar hay que emparejarlos de nuevo.
/// Basta con que el navegador esté abierto y su extensión hable con Hush, aunque no rellenes nada: uno que
/// abres a diario con las sesiones ya iniciadas no debe desconectarse.
public struct PairedBrowsers: Equatable {
    public static let unusedLimit: TimeInterval = 30 * 24 * 60 * 60

    /// Identificador de la extensión → nombre del navegador.
    public private(set) var names: [String: String]
    public private(set) var lastUsed: [String: Date]

    public init(names: [String: String] = [:], lastUsed: [String: Date] = [:]) {
        self.names = names
        self.lastUsed = lastUsed
    }

    public mutating func add(_ client: String, name: String, now: Date = .now) {
        names[client] = name
        lastUsed[client] = now
    }

    public mutating func remove(_ client: String) {
        names[client] = nil
        lastUsed[client] = nil
    }

    /// Como mucho un cambio por minuto: la extensión manda muchos mensajes seguidos y cada cambio se guarda.
    public mutating func markUsed(_ client: String, now: Date = .now) {
        guard names[client] != nil else { return }
        if let last = lastUsed[client], last <= now, now.timeIntervalSince(last) < 60 { return }
        lastUsed[client] = now
    }

    public mutating func removeUnused(now: Date = .now) {
        for client in names.keys {
            // Sin fecha (emparejado con una versión anterior) o con una futura (el reloj iba mal), se cuenta desde hoy.
            guard let last = lastUsed[client], last <= now else { lastUsed[client] = now; continue }
            if now.timeIntervalSince(last) >= Self.unusedLimit { remove(client) }
        }
    }
}
