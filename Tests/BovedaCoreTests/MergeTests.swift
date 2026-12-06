import Foundation
import KDBXKit
import Testing
@testable import BovedaCore

/// Dos copias de la misma base (Mac y móvil), cada una con sus cambios, y se juntan.
@Suite struct MergeTests {
    private func pair() throws -> (Vault, Vault, UUID) {
        let vault = try VaultTests.makeVault(in: try VaultTests.tempDir())
        let id = try #require(vault.root.entries.first?.uuid)
        return (vault, vault, id)
    }

    /// Cambios con una fecha clara (las de los tests van tan seguidas que podrían coincidir).
    private func edit(_ vault: inout Vault, _ id: UUID, at seconds: TimeInterval, _ body: (inout KDBX.Entry) -> Void) {
        vault.updateEntry(id, body)
        vault.root.mutateEntry(id) { $0.times?.lastModificationTime = Date(timeIntervalSinceNow: seconds) }
    }

    @Test func changesOnBothSidesAreKept() throws {
        var (mac, phone, id) = try pair()
        edit(&mac, id, at: 10) { $0.set(FieldKey.notes, "desde el Mac") }
        let added = SaveLogin.makeEntry(title: "Netflix", user: "d", password: "x", url: "https://netflix.com", notes: "")
        phone.addEntry(added, to: phone.root.uuid)
        let summary = mac.merge(from: phone)
        #expect(mac.locate(id)?.entry.notes == "desde el Mac")
        #expect(mac.locate(added.uuid) != nil)
        #expect(summary.added == 1)
    }

    @Test func newestEditWinsAndTheOtherGoesToHistory() throws {
        var (mac, phone, id) = try pair()
        edit(&mac, id, at: 10) { $0.set(FieldKey.password, "del-mac", protected: true) }
        edit(&phone, id, at: 20) { $0.set(FieldKey.password, "del-movil", protected: true) }
        mac.merge(from: phone)
        let entry = try #require(mac.locate(id)?.entry)
        #expect(entry.string(FieldKey.password) == "del-movil")
        let old = entry.history.map { $0.string(FieldKey.password) }
        #expect(old.contains("del-mac") && old.contains("s3creta"))
        // Juntar otra vez no cambia nada ni repite historial.
        let before = mac.root
        mac.merge(from: phone)
        #expect(mac.root == before)
    }

    @Test func olderRemoteEditOnlyAddsHistory() throws {
        var (mac, phone, id) = try pair()
        edit(&phone, id, at: 10) { $0.set(FieldKey.password, "del-movil", protected: true) }
        edit(&mac, id, at: 20) { $0.set(FieldKey.password, "del-mac", protected: true) }
        mac.merge(from: phone)
        let entry = try #require(mac.locate(id)?.entry)
        #expect(entry.string(FieldKey.password) == "del-mac")
        #expect(entry.history.contains { $0.string(FieldKey.password) == "del-movil" })
    }

    @Test func deletionsAreRespectedUnlessEditedLater() throws {
        var (mac, phone, id) = try pair()
        let other = SaveLogin.makeEntry(title: "Banco", user: "d", password: "x", url: "https://bbva.es", notes: "")
        mac.addEntry(other, to: mac.root.uuid)
        phone.addEntry(other, to: phone.root.uuid)
        // El móvil borra las dos del todo; el Mac cambia una después.
        phone.content.database.root.deletedObjects.append(KDBX.DeletedObject(uuid: id, deletionTime: Date(timeIntervalSinceNow: 5)))
        phone.content.database.root.deletedObjects.append(KDBX.DeletedObject(uuid: other.uuid, deletionTime: Date(timeIntervalSinceNow: 5)))
        _ = phone.root.removeEntry(id)
        _ = phone.root.removeEntry(other.uuid)
        edit(&mac, other.uuid, at: 30) { $0.set(FieldKey.notes, "cambiada después") }
        let summary = mac.merge(from: phone)
        #expect(mac.locate(id) == nil)
        #expect(mac.locate(other.uuid) != nil)
        #expect(summary.removed == 1)
        #expect(mac.content.database.root.deletedObjects.contains { $0.uuid == id })
        #expect(!mac.content.database.root.deletedObjects.contains { $0.uuid == other.uuid })
        // Y lo borrado no vuelve al juntar al revés.
        phone.merge(from: mac)
        #expect(phone.locate(id) == nil && phone.locate(other.uuid) != nil)
    }

    @Test func movingToTheRecycleBinTravels() throws {
        var (mac, phone, id) = try pair()
        phone.deleteEntry(id) // a la papelera
        let bin = try #require(phone.recycleBinUUID)
        phone.root.mutateEntry(id) { $0.times?.locationChanged = Date(timeIntervalSinceNow: 10) }
        mac.merge(from: phone)
        #expect(mac.recycleBinUUID == bin)
        #expect(mac.isInRecycleBin(id))
    }

    @Test func attachmentsAreCopiedAndTheResultSavesAndReopens() throws {
        var (mac, phone, id) = try pair()
        phone.addAttachment(named: "nota.txt", data: Data("hola".utf8), to: id)
        phone.root.mutateEntry(id) { $0.times?.lastModificationTime = Date(timeIntervalSinceNow: 10) }
        mac.addAttachment(named: "otra.txt", data: Data("otra cosa".utf8), to: id)
        mac.root.mutateEntry(id) { $0.times?.lastModificationTime = Date(timeIntervalSinceNow: 5) }
        mac.merge(from: phone)
        let entry = try #require(mac.locate(id)?.entry)
        #expect(mac.attachmentData(named: "nota.txt", in: entry) == Data("hola".utf8))
        // La versión del Mac, con su adjunto, queda en el historial.
        #expect(entry.history.contains { mac.attachmentData(named: "otra.txt", in: $0) == Data("otra cosa".utf8) })
        try mac.save(backups: BackupStore(directory: try VaultTests.tempDir()))
        let reopened = try Vault.open(url: mac.url, unlock: mac.unlock)
        let saved = try #require(reopened.locate(id)?.entry)
        #expect(reopened.attachmentData(named: "nota.txt", in: saved) == Data("hola".utf8))
    }

    @Test func groupsAreMergedInPlace() throws {
        var (mac, phone, id) = try pair()
        let folder = phone.addGroup(named: "Trabajo", to: phone.root.uuid)
        phone.moveEntry(id, to: folder)
        phone.root.mutateEntry(id) { $0.times?.locationChanged = Date(timeIntervalSinceNow: 10) }
        mac.merge(from: phone)
        #expect(mac.locate(id)?.group.uuid == folder)
        #expect(mac.root.group(folder)?.name == "Trabajo")
    }
}
