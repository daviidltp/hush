import Foundation
import KDBXKit
import Testing
@testable import BovedaCore

/// Hush para Windows (`windows/`) y Hush para Mac comparten archivo: lo que escribe uno lo abre el otro.
/// `hush-windows.kdbx` lo genera Windows (`HUSH_WRITE_FIXTURE=1 cargo test write_windows_fixture`);
/// `hush-mac.kdbx`, esta suite con `HUSH_WRITE_FIXTURE=1 swift test --filter WindowsCompatTests`.
@Suite struct WindowsCompatTests {
    static let password = "hush-fixture-password"
    static var fixtures: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures") }

    @Test func opensVaultWrittenByWindows() throws {
        let url = Self.fixtures.appendingPathComponent("hush-windows.kdbx")
        let vault = try Vault.open(url: url, unlock: UnlockData(masterPassword: Self.password))
        let entries = vault.root.allEntries()
        let login = try #require(entries.first { $0.title == "Creada en Windows" })
        #expect(login.string(FieldKey.password) == "segunda")
        #expect(login.userName == "david")
        #expect(TOTP.from(login) != nil)
        #expect(login.history.map { $0.string(FieldKey.password) } == ["s3cret-Password!"])
        let card = try #require(entries.first { $0.title == "Tarjeta de Windows" })
        #expect(card.kind == .card)
        #expect(card.string(CardField.number) == "4111111111111111")
        let trashed = try #require(entries.first { $0.title == "Borrada" })
        #expect(vault.isInRecycleBin(trashed.uuid))
    }

    @Test func keepsMacDataAfterEditingOnWindows() throws {
        let url = Self.fixtures.appendingPathComponent("hush-mac-edited-on-windows.kdbx")
        let vault = try Vault.open(url: url, unlock: UnlockData(masterPassword: Self.password))
        let github = try #require(vault.root.allEntries().first { $0.title == "GitHub" })
        #expect(github.string(FieldKey.password) == "windows-password")
        #expect(github.history.map { $0.string(FieldKey.password) } == ["mac-password-1", "mac-password-1", "mac-password-2"])
        #expect(github.hiddenFromAgents)
        #expect(github.hasPasskey)
        let attachments = vault.attachments(of: github)
        #expect(attachments.map(\.name) == ["recuperacion.txt"])
        #expect(vault.attachmentData(named: "recuperacion.txt", in: github) == Data("códigos".utf8))
        let card = try #require(vault.root.allEntries().first { $0.title == "Visa" })
        #expect(card.kind == .card)
    }

    @Test func writeMacFixture() throws {
        guard ProcessInfo.processInfo.environment["HUSH_WRITE_FIXTURE"] != nil else { return }
        let url = Self.fixtures.appendingPathComponent("hush-mac.kdbx")
        try? FileManager.default.removeItem(at: url)
        var vault = try Vault.create(at: url, name: "Mac", unlock: UnlockData(masterPassword: Self.password))
        var github = KDBX.Entry.make(title: "GitHub")
        github.set(FieldKey.userName, "david")
        github.set(FieldKey.password, "mac-password-1")
        github.set(FieldKey.url, "https://github.com")
        vault.addEntry(github, to: vault.root.uuid)
        vault.addAttachment(named: "recuperacion.txt", data: Data("códigos".utf8), to: github.uuid)
        vault.updateEntry(github.uuid) { entry in
            entry.set(FieldKey.password, "mac-password-2")
            entry.setHiddenFromAgents(true)
            Passkey.make(relyingParty: "github.com", userName: "david", userHandle: Data([1, 2, 3])).write(into: &entry)
        }
        var card = KDBX.Entry.make(title: "Visa")
        card.setKind(.card)
        card.set(CardField.number, "4111111111111111", protected: true)
        vault.addEntry(card, to: vault.root.uuid)
        try vault.save(backups: BackupStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("hush-fixture-backups")))
    }
}
