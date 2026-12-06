import Foundation
import KDBXKit
import Testing
@testable import BovedaCore

@Suite struct AgentAccessTests {
    /// GitHub (visible), Banco (privada), una tarjeta y un grupo «Personal» privado con Gmail dentro.
    private func vault() throws -> (vault: Vault, github: UUID, bank: UUID, card: UUID, gmail: UUID, personal: UUID) {
        var vault = try VaultTests.makeVault(in: try VaultTests.tempDir())
        let github = try #require(vault.root.entries.first?.uuid)
        vault.updateEntry(github) {
            $0.set("API key", "ghp_123", protected: true)
            $0.set("otp", "otpauth://totp/GitHub?secret=JBSWY3DPEHPK3PXP")
        }
        var bank = KDBX.Entry.make(title: "Banco")
        bank.set(FieldKey.password, "1234")
        bank.setHiddenFromAgents(true)
        var card = KDBX.Entry.make(title: "Visa")
        card.setKind(.card)
        card.set(CardField.number, "4111111111111111")
        let root = vault.root.uuid
        vault.addEntry(bank, to: root)
        vault.addEntry(card, to: root)
        let personal = vault.addGroup(named: "Personal", to: root)
        var gmail = KDBX.Entry.make(title: "Gmail")
        gmail.set(FieldKey.password, "correo")
        vault.addEntry(gmail, to: personal)
        vault.setHiddenFromAgents(group: personal, true)
        return (vault, github, bank.uuid, card.uuid, gmail.uuid, personal)
    }

    @Test func privateEntriesGroupsAndCardsAreLeftOut() throws {
        let v = try vault()
        #expect(v.vault.agentEntries.map(\.title) == ["GitHub"])
        #expect(v.vault.isVisibleToAgents(v.github))
        #expect(!v.vault.isVisibleToAgents(v.bank))
        #expect(!v.vault.isVisibleToAgents(v.card))
        #expect(!v.vault.isVisibleToAgents(v.gmail))
        #expect(v.vault.isInHiddenGroup(v.gmail))
        #expect(v.vault.agentView.locate(v.gmail) == nil)
    }

    @Test func unhidingGivesAccessBack() throws {
        var v = try vault()
        v.vault.setHiddenFromAgents(group: v.personal, false)
        v.vault.setHiddenFromAgents(entry: v.bank, false)
        #expect(Set(v.vault.agentEntries.map(\.title)) == ["GitHub", "Banco", "Gmail"])
    }

    @Test func recycleBinIsLeftOut() throws {
        var v = try vault()
        v.vault.deleteEntry(v.github)
        #expect(!v.vault.isVisibleToAgents(v.github))
        #expect(!v.vault.agentEntries.contains { $0.uuid == v.github })
    }

    @Test func detailGivesCodeAndFieldsButNotTheSeed() throws {
        let v = try vault()
        let view = v.vault.agentView
        let entry = try #require(view.locate(v.github)?.entry)
        let detail = view.agentDetail(entry)
        #expect(detail["password"] as? String == "s3creta")
        #expect((detail["totp"] as? String)?.count == 6)
        let fields = try #require(detail["fields"] as? [String: String])
        #expect(fields == ["API key": "ghp_123"])
        // Al buscar no sale ningún secreto, solo los nombres de los campos.
        let summary = view.agentSummary(entry)
        #expect(summary["password"] == nil)
        #expect(summary["fields"] as? [String] == ["API key"])
    }

    @Test func referencesDoNotRevealPrivateEntries() throws {
        var v = try vault()
        let bank = try #require(v.vault.locate(v.bank)?.entry)
        v.vault.updateEntry(v.github) { $0.set(FieldKey.password, FieldReference.make(field: "P", to: bank)) }
        let view = v.vault.agentView
        let detail = view.agentDetail(try #require(view.locate(v.github)?.entry))
        #expect(detail["password"] as? String != "1234")
    }
}
