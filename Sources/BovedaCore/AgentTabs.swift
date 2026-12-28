import Foundation

/// Una reserva no da permiso para usar la cuenta. Solo asocia la siguiente petición
/// del mismo agente y cuenta a una pestaña de una conexión nativa ya emparejada.
public struct AgentTabs {
    public struct Destination: Equatable {
        public let connection: UUID
        public let client: String
        public let tabID: Int

        public init(connection: UUID, client: String, tabID: Int) {
            self.connection = connection
            self.client = client
            self.tabID = tabID
        }
    }

    private struct Reservation {
        let agent: String
        let vault: URL
        let entry: UUID
        let expires: ContinuousClock.Instant
        var destination: Destination?
    }

    private var reservations: [String: Reservation] = [:]
    public init() {}

    public mutating func reserve(agent: String, vault: URL, entry: UUID, now: ContinuousClock.Instant = .now) -> String {
        reservations = reservations.filter { $0.value.expires > now }
        let token = UUID().uuidString.lowercased()
        reservations[token] = Reservation(agent: agent, vault: vault, entry: entry, expires: now + .seconds(300))
        return token
    }

    public mutating func bind(_ token: String, to destination: Destination, now: ContinuousClock.Instant = .now) -> Bool {
        guard destination.tabID >= 0, let reservation = reservations[token], reservation.expires > now else { return false }
        if let prior = reservation.destination {
            if prior == destination { return true }
            // Dos pestañas reclaman la misma reserva: no elegir ninguna.
            reservations[token] = nil
            return false
        }
        // Una pestaña reutilizada deja de pertenecer a la reserva anterior.
        reservations = reservations.filter { $0.value.destination != destination }
        reservations[token]?.destination = destination
        return true
    }

    public func destination(for tab: String, agent: String, vault: URL, entry: UUID,
                            now: ContinuousClock.Instant = .now, minimumRemaining: Duration = .zero) -> Destination? {
        guard tab.hasPrefix("hush:"), let reservation = reservations[String(tab.dropFirst(5))],
              reservation.agent == agent, reservation.vault == vault, reservation.entry == entry,
              reservation.expires > now + minimumRemaining else { return nil }
        return reservation.destination
    }
}

extension AgentTabs {
    public struct Frame: Equatable {
        let id: Int
        public let origin: String
        let document: String
        let user: Bool
        let password: Bool

        init?(_ info: [String: Any]) {
            guard let id = info["frameId"] as? Int, id >= 0,
                  let origin = info["origin"] as? String, origin.hasPrefix("https://") || origin.hasPrefix("http://"),
                  let document = info["document"] as? String, !document.isEmpty else { return nil }
            self.id = id
            self.origin = origin
            self.document = document
            user = info["user"] as? Bool == true
            password = info["password"] as? Bool == true
        }

        public var target: [String: Any] { ["frameId": id, "origin": origin, "document": document] }
    }

    public enum Choice: Equatable {
        case fill(top: Frame, frame: Frame)
        case refuse(String)
    }

    /// Mismas comprobaciones de sitio y prioridad de contraseña que en browse.
    public static func choose(_ info: [[String: Any]], matches: (String) -> Bool) -> Choice {
        let frames = info.compactMap(Frame.init)
        guard let top = frames.first(where: { $0.id == 0 }), Set(frames.map(\.id)).count == frames.count
        else { return .refuse("no-page") }
        let candidates = frames.map { frame in
            BrowseFill.Frame(path: frame.id == 0 ? [] : [frame.id], url: frame.origin, origin: frame.origin,
                             user: frame.user, password: frame.password)
        }
        switch BrowseFill.choose(candidates, matches: matches) {
        case let .refuse(code): return .refuse(code)
        case let .fill(chosen, _):
            guard let frame = frames.first(where: { $0.id == (chosen.path.first ?? 0) }) else { return .refuse("no-page") }
            return .fill(top: top, frame: frame)
        }
    }
}
