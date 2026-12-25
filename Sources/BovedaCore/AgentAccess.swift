import Foundation
import KDBXKit

// MARK: - Acceso de los agentes (Claude Code, Codex…)

/// Los agentes ven toda la base salvo lo que marques como privado (una entrada o un grupo entero),
/// y la papelera. De las tarjetas solo ven el título, la marca y las cuatro últimas cifras. La marca va en los datos propios de la entrada o del grupo, así que viaja con la base
/// (iCloud, otras apps KeePass la conservan aunque no la entiendan).
public enum AgentAccess {
    public static let hiddenKey = "Hush_SinAgentes"

    /// Campos que nunca se dan tal cual: los del 2FA (se da el código, no la semilla), las passkeys y los datos internos.
    public static func isInternalField(_ key: String) -> Bool {
        FieldKey.standard.contains(key) || TOTP.fieldKeys.contains(key) || key.hasPrefix("KPEX_PASSKEY_") || key.hasPrefix("Boveda_")
    }

    /// Texto que escribe el agente (el motivo, lo que busca, un título) listo para el aviso de Touch ID. No es de fiar: se deja en
    /// una línea corta, sin caracteres invisibles ni comillas, para que no pueda hacerse pasar por texto de Hush.
    public static func promptText(_ raw: String?, limit: Int = 160) -> String? {
        var clean = String.UnicodeScalarView()
        var marks = 2  // Sin letra delante no se admiten acentos sueltos, y nunca más de dos seguidos (taparían el aviso).
        for scalar in (raw ?? "").unicodeScalars.prefix(limit * 20) {
            // U+2800 es un braille en blanco: no se ve, pero no cuenta como espacio ni como invisible.
            if scalar.properties.isDefaultIgnorableCodePoint || scalar == "\u{2800}" { continue }
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator, .spaceSeparator:
                clean.append(" ")
                marks = 2
            case .format, .privateUse, .surrogate, .unassigned: continue
            case .nonspacingMark, .spacingMark, .enclosingMark:
                guard marks < 2 else { continue }
                clean.append(scalar)
                marks += 1
            default:
                clean.append(scalar.properties.isQuotationMark ? "'" : scalar)
                marks = 0
            }
        }
        let line = String(clean).split(separator: " ").joined(separator: " ")
        guard !line.isEmpty else { return nil }
        return line.count > limit ? line.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…" : line
    }

    /// Un título (o un grupo) sin números largos: alguien puede haber llamado «Visa 4111 1111 1111 1111» a su tarjeta.
    public static func safeTitle(_ text: String) -> String {
        text.replacingOccurrences(of: #"\d(?:[ .\-_]*\d){11,}"#, with: "••••", options: .regularExpression)
    }

    /// Lo que se puede decir de una tarjeta. Las cifras, solo si es un número entero: de uno corto serían casi todo.
    public static func cardSummary(_ entry: KDBX.Entry) -> (brand: CardBrand?, last4: String?) {
        let number = entry.string(CardField.number)
        guard !FieldReference.contains(number), (12...19).contains(number.filter(\.isNumber).count) else { return (nil, nil) }
        let summary = FormFill.cardSummary(entry)
        return (summary.brand, summary.last4)
    }
}

public extension KDBX.Entry {
    private static let askKey = "Hush_AgentConfirmation"
    var requiresAgentConfirmation: Bool { customData.contains { $0.key == Self.askKey } }

    mutating func setAgentConfirmation(_ enabled: Bool) {
        customData.removeAll { $0.key == Self.askKey }
        if enabled { customData.append(KDBX.CustomDataItem(key: Self.askKey, value: "1")) }
    }

    func needsAgentPrompt(automatic: Bool, field: String) -> Bool {
        !automatic || requiresAgentConfirmation || [string(field), userName, url].contains {
            $0.localizedCaseInsensitiveContains("{REF:")
        }
    }

    var hiddenFromAgents: Bool { customData.contains { $0.key == AgentAccess.hiddenKey } }

    mutating func setHiddenFromAgents(_ hidden: Bool) {
        customData.removeAll { $0.key == AgentAccess.hiddenKey }
        if hidden { customData.append(KDBX.CustomDataItem(key: AgentAccess.hiddenKey, value: "1")) }
    }
}

extension KDBX.Entry {
    /// La tarjeta como la ven los agentes: solo título, marca y últimas cifras. Como el resto no está en la copia, ninguna
    /// respuesta ni referencia ({REF:N@…} a sus notas) puede sacarlo.
    var agentCard: KDBX.Entry {
        let summary = AgentAccess.cardSummary(self)
        var card = self
        card.strings = []
        card.history = []
        card.binaries = []
        card.set(FieldKey.title, AgentAccess.safeTitle(title))
        if let brand = summary.brand { card.set("brand", brand.name) }
        if let last4 = summary.last4 { card.set("last4", last4) }
        card.setKind(.card)
        return card
    }
}

public extension KDBX.Group {
    var hiddenFromAgents: Bool { customData.contains { $0.key == AgentAccess.hiddenKey } }

    mutating func setHiddenFromAgents(_ hidden: Bool) {
        customData.removeAll { $0.key == AgentAccess.hiddenKey }
        if hidden { customData.append(KDBX.CustomDataItem(key: AgentAccess.hiddenKey, value: "1")) }
    }

    /// Entradas que pueden ver los agentes: se salta los grupos privados (con todo lo que tengan dentro).
    func agentEntries(excluding excluded: Set<UUID>) -> [KDBX.Entry] {
        guard !excluded.contains(uuid), !hiddenFromAgents else { return [] }
        return entries.filter { !$0.hiddenFromAgents } + groups.flatMap { $0.agentEntries(excluding: excluded) }
    }
}

public extension Vault {
    /// Lo que un agente puede pedir de esta base.
    var agentEntries: [KDBX.Entry] { root.agentEntries(excluding: excludedFromBrowsing) }

    /// Si un agente puede leer esta entrada (también mira si algún grupo por encima es privado).
    func isVisibleToAgents(_ id: UUID) -> Bool {
        guard let located = locate(id), !isInRecycleBin(id) else { return false }
        return !located.entry.hiddenFromAgents && !located.groupPath.contains { $0.hiddenFromAgents }
    }

    /// Si la entrada queda fuera por estar en un grupo privado (para explicarlo en la ficha).
    func isInHiddenGroup(_ id: UUID) -> Bool {
        locate(id)?.groupPath.contains { $0.hiddenFromAgents } ?? false
    }

    mutating func setHiddenFromAgents(entry id: UUID, _ hidden: Bool) {
        root.mutateEntry(id) { entry in
            entry.setHiddenFromAgents(hidden)
            entry.times?.lastModificationTime = Date()
        }
    }

    mutating func setHiddenFromAgents(group id: UUID, _ hidden: Bool) {
        root.mutateGroup(id) { group in
            group.setHiddenFromAgents(hidden)
            group.times?.lastModificationTime = Date()
        }
    }

    /// Copia de la base sin lo privado y con las tarjetas vacías (`agentCard`). Las referencias ({REF:…}) se resuelven sobre ella, para que una entrada
    /// visible que apunta a la contraseña de una privada no la destape.
    var agentView: Vault {
        var copy = self
        func prune(_ group: inout KDBX.Group) {
            group.entries.removeAll { $0.hiddenFromAgents }
            for index in group.entries.indices where group.entries[index].kind == .card { group.entries[index] = group.entries[index].agentCard }
            group.groups.removeAll { $0.hiddenFromAgents || excludedFromBrowsing.contains($0.uuid) }
            for index in group.groups.indices { prune(&group.groups[index]) }
        }
        prune(&copy.root)
        return copy
    }

    /// Resumen de una entrada para buscar: sin contraseñas. Llámalo sobre `agentView`.
    func agentSummary(_ entry: KDBX.Entry) -> [String: Any] {
        let group = locate(entry.uuid)?.groupPath.dropFirst().map(\.displayName).joined(separator: "/") ?? ""
        if entry.kind == .card {
            var item: [String: Any] = ["id": entry.uuid.uuidString, "title": entry.title, "type": EntryKind.card.rawValue]
            for key in ["brand", "last4"] where !entry.string(key).isEmpty { item[key] = entry.string(key) }
            if !group.isEmpty { item["group"] = AgentAccess.safeTitle(group) }
            return item
        }
        var item: [String: Any] = [
            "id": entry.uuid.uuidString, "title": entry.title, "type": entry.kind.rawValue,
            "username": resolve(entry.userName), "url": resolve(entry.url), "has_totp": TOTP.from(entry) != nil,
        ]
        let extra = entry.strings.map(\.key).filter { !AgentAccess.isInternalField($0) }
        if !extra.isEmpty { item["fields"] = extra }
        if !group.isEmpty { item["group"] = group }
        return item
    }

    /// La entrada para el agente (llámalo sobre `agentView`): usuario, código 2FA del momento, notas y campos propios sin proteger.
    /// La contraseña y los campos protegidos nunca se dan: el agente entra con el autorrelleno de la extensión, que la escribe
    /// en la página sin que pase por él (ni por el historial del hilo).
    /// De una tarjeta, lo mismo que al buscar: sus notas pueden llevar el PIN.
    func agentDetail(_ entry: KDBX.Entry, now: Date = Date()) -> [String: Any] {
        var item = agentSummary(entry)
        if entry.kind == .card { return item }
        item["has_password"] = !entry.string(FieldKey.password).isEmpty
        if !entry.notes.isEmpty { item["notes"] = resolve(entry.notes) }
        if let totp = TOTP.from(entry) { item["totp"] = totp.code(at: now) }
        var fields: [String: String] = [:]
        var secret: [String] = []
        for field in entry.strings where !AgentAccess.isInternalField(field.key) {
            if entry.isProtected(field.key) { secret.append(field.key) } else { fields[field.key] = resolve(field.value.revealedString) }
        }
        if !fields.isEmpty { item["fields"] = fields } else { item["fields"] = nil }
        if !secret.isEmpty { item["hidden_fields"] = secret }
        // Una nota o un campo con {PASSWORD} o una referencia la destaparía al resolverse: se tapa cualquier secreto que aparezca.
        let secrets = ([entry.string(FieldKey.password)] + secret.map { entry.string($0) }).map { resolve($0) }.filter { $0.count >= 4 }
        func scrub(_ text: String) -> String { secrets.reduce(text) { $0.replacingOccurrences(of: $1, with: "••••") } }
        for key in ["username", "url", "notes"] { if let text = item[key] as? String { item[key] = scrub(text) } }
        if let plain = item["fields"] as? [String: String] { item["fields"] = plain.mapValues(scrub) }
        return item
    }
}
