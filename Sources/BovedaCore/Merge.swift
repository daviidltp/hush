import Foundation
import KDBXKit

/// Lo que ha cambiado al juntar dos bases.
public struct MergeSummary: Equatable {
    public var added = 0
    public var updated = 0
    public var removed = 0

    public init(added: Int = 0, updated: Int = 0, removed: Int = 0) {
        self.added = added
        self.updated = updated
        self.removed = removed
    }

    public var isEmpty: Bool { added == 0 && updated == 0 && removed == 0 }
}

/// Juntar dos versiones de una base (la de aquí y la del archivo que cambió en otro dispositivo), o meter
/// en esta otra base distinta. Se hace entrada a entrada, por UUID, como KeePassXC al sincronizar:
/// - La misma entrada en las dos: gana la modificada más tarde y la otra versión queda en su historial.
/// - Solo en una: se añade, salvo que la otra la borrara después de su último cambio (DeletedObjects).
/// - Lo que una borró y la otra no tocó después, se borra. La papelera es un grupo más: se respeta igual.
/// - Los grupos se juntan igual (nombre, icono, sitio), y los adjuntos e iconos de la otra se copian.
public extension Vault {
    @discardableResult
    mutating func merge(from other: Vault) -> MergeSummary {
        var summary = MergeSummary()
        let otherRoot = other.root.uuid

        // Borrados de las dos, con la fecha más reciente de cada uno.
        var deleted: [UUID: Date] = [:]
        for item in content.database.root.deletedObjects + other.content.database.root.deletedObjects {
            deleted[item.uuid] = max(deleted[item.uuid] ?? .distantPast, item.deletionTime)
        }
        // Si cada copia creó su propia papelera, la de la otra cuenta como la de aquí (si no, lo borrado reaparecería).
        let myBin = content.database.meta.recycleBinUUID.flatMap { root.group($0) != nil ? $0 : nil }
        let otherBin = other.content.database.meta.recycleBinUUID
        func parent(_ id: UUID) -> UUID {
            if id == otherRoot { return root.uuid }
            if let myBin, let otherBin, id == otherBin { return myBin }
            return id
        }
        func wasDeleted(_ id: UUID, after times: KDBX.Times?) -> Bool {
            guard let date = deleted[id] else { return false }
            return date >= Self.modified(times)
        }

        // Iconos propios de la otra base que aquí no están.
        let icons = Set(content.database.meta.customIcons.map(\.uuid))
        content.database.meta.customIcons += other.content.database.meta.customIcons.filter { !icons.contains($0.uuid) }

        // 1. Grupos, de arriba abajo para que el padre ya exista.
        for (group, parentID) in Self.groupsWithParent(other.root) where group.uuid != otherRoot && parent(group.uuid) == group.uuid {
            if let mine = root.group(group.uuid) {
                if Self.modified(group.times) > Self.modified(mine.times) {
                    root.mutateGroup(group.uuid) { target in
                        let entries = target.entries, groups = target.groups, times = target.times, previous = target.previousParentGroup
                        target = group
                        target.entries = entries
                        target.groups = groups
                        // El sitio (y de dónde venía) se decide aparte, por quien lo movió más tarde.
                        target.times?.locationChanged = times?.locationChanged
                        target.previousParentGroup = previous
                    }
                }
                if (group.times?.locationChanged ?? .distantPast) > (mine.times?.locationChanged ?? .distantPast) {
                    moveGroup(group.uuid, to: parent(parentID), at: group.times?.locationChanged)
                    root.mutateGroup(group.uuid) { $0.previousParentGroup = group.previousParentGroup }
                }
            } else if !wasDeleted(group.uuid, after: group.times) {
                var shell = group
                shell.entries = []
                shell.groups = []
                let target = root.group(parent(parentID)) != nil ? parent(parentID) : root.uuid
                root.mutateGroup(target) { $0.groups.append(shell) }
            }
        }

        // 2. Entradas.
        let limit = historyLimit
        for (entry, parentID) in Self.entriesWithParent(other.root) {
            var theirs = importing(entry, from: other)
            if let located = locate(entry.uuid) {
                let mine = located.entry
                guard theirs != mine else { continue }
                let mineDate = Self.modified(mine.times), theirsDate = Self.modified(theirs.times)
                var merged: KDBX.Entry
                if theirsDate > mineDate {
                    merged = theirs
                    merged.history = Self.history(theirs.history, mine.history + [Self.withoutHistory(mine)], limit: limit)
                    summary.updated += 1
                } else {
                    // Más antigua o del mismo segundo (KDBX guarda segundos): se queda la de aquí y la otra al historial.
                    merged = mine
                    let other = Self.withoutHistory(theirs)
                    let extra = other == Self.withoutHistory(mine) ? [] : [other]
                    merged.history = Self.history(mine.history, theirs.history + extra, limit: limit)
                }
                // El sitio (grupo) también lo decide quien lo movió más tarde.
                let moved = (theirs.times?.locationChanged ?? .distantPast) > (mine.times?.locationChanged ?? .distantPast)
                merged.times?.locationChanged = moved ? theirs.times?.locationChanged : mine.times?.locationChanged
                // De dónde venía (para restaurar desde la papelera), del mismo lado que el sitio.
                merged.previousParentGroup = moved ? theirs.previousParentGroup : mine.previousParentGroup
                if moved, located.group.uuid != parent(parentID), root.group(parent(parentID)) != nil {
                    _ = root.removeEntry(entry.uuid)
                    root.mutateGroup(parent(parentID)) { $0.entries.append(merged) }
                } else if merged != mine {
                    root.mutateEntry(entry.uuid) { $0 = merged }
                }
            } else if !wasDeleted(entry.uuid, after: entry.times) {
                theirs.history = Self.history(theirs.history, [], limit: limit)
                let target = root.group(parent(parentID)) != nil ? parent(parentID) : root.uuid
                root.mutateGroup(target) { $0.entries.append(theirs) }
                summary.added += 1
            }
        }

        // 3. Lo que la otra borró y aquí no se ha tocado después. Primero las entradas; luego los grupos que
        // quedan vacíos, de los hijos a los padres (se repite mientras se vacíe alguno).
        let removals = other.content.database.root.deletedObjects
        for item in removals {
            if let located = locate(item.uuid), item.deletionTime >= Self.modified(located.entry.times) {
                _ = root.removeEntry(item.uuid)
                summary.removed += 1
            }
        }
        var removedGroup = true
        while removedGroup {
            removedGroup = false
            for item in removals {
                if let group = root.group(item.uuid), item.uuid != root.uuid, item.deletionTime >= Self.modified(group.times),
                   group.entries.isEmpty, group.groups.isEmpty {
                    _ = root.removeGroup(item.uuid)
                    removedGroup = true
                }
            }
        }

        // Los borrados quedan apuntados (sin lo que sigue vivo porque se cambió después), para la próxima vez.
        var alive = Set(root.allEntries().map(\.uuid))
        alive.formUnion(root.flattened().map(\.group.uuid))
        content.database.root.deletedObjects = deleted.filter { !alive.contains($0.key) }
            .map { KDBX.DeletedObject(uuid: $0.key, deletionTime: $0.value) }
            .sorted { $0.deletionTime < $1.deletionTime }
        // Papelera: si aquí no hay (o apunta a un grupo que no existe), la de la otra.
        if content.database.meta.recycleBinUUID.flatMap(root.group) == nil,
           let bin = other.content.database.meta.recycleBinUUID, root.group(bin) != nil {
            content.database.meta.recycleBinUUID = bin
        }
        compactAttachments()
        return summary
    }
}

extension Vault {
    static func modified(_ times: KDBX.Times?) -> Date { times?.lastModificationTime ?? .distantPast }

    static func withoutHistory(_ entry: KDBX.Entry) -> KDBX.Entry {
        var copy = entry
        copy.history = []
        return copy
    }

    /// Historial juntado: sin repetir versiones (mismo contenido), de la más antigua a la más
    /// reciente y recortado al límite de la base.
    static func history(_ base: [KDBX.Entry], _ extra: [KDBX.Entry], limit: Int?) -> [KDBX.Entry] {
        var all: [KDBX.Entry] = []
        for version in base + extra {
            let plain = withoutHistory(version)
            guard !all.contains(plain) else { continue }
            all.append(plain)
        }
        all.sort { modified($0.times) < modified($1.times) }
        if let limit, all.count > limit { all.removeFirst(all.count - limit) }
        return all
    }

    static func groupsWithParent(_ group: KDBX.Group, parent: UUID? = nil) -> [(KDBX.Group, UUID)] {
        [(group, parent ?? group.uuid)] + group.groups.flatMap { groupsWithParent($0, parent: group.uuid) }
    }

    static func entriesWithParent(_ group: KDBX.Group) -> [(KDBX.Entry, UUID)] {
        group.entries.map { ($0, group.uuid) } + group.groups.flatMap(entriesWithParent)
    }

    /// La entrada de la otra base con sus adjuntos copiados aquí (los adjuntos van por posición en el archivo).
    mutating func importing(_ entry: KDBX.Entry, from other: Vault) -> KDBX.Entry {
        var copy = entry
        copy.binaries = entry.binaries.map { binary in
            guard case let .ref(index) = binary.value else { return binary }
            let pool = other.content.innerHeader.binaryContent
            guard pool.indices.contains(Int(index)) else { return binary }
            return KDBX.ProtectedBinary(key: binary.key, value: .ref(UInt32(poolIndex(for: pool[Int(index)].data))))
        }
        copy.history = entry.history.map { importing($0, from: other) }
        return copy
    }

    /// Mueve un grupo a otro padre, si el destino existe y no está dentro del propio grupo.
    mutating func moveGroup(_ id: UUID, to target: UUID, at date: Date?) {
        guard id != root.uuid, let group = root.group(id), group.group(target) == nil, root.group(target) != nil,
              !(root.group(target)?.groups.contains { $0.uuid == id } ?? false) else { return }
        guard var moved = root.removeGroup(id) else { return }
        moved.times?.locationChanged = date
        root.mutateGroup(target) { $0.groups.append(moved) }
    }
}
