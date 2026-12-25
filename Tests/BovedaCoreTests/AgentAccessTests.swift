import Foundation
import KDBXKit
import Testing
@testable import BovedaCore

@Suite struct AgentAccessTests {
    @Test func promptTextCannotPassAsHushText() {
        #expect(AgentAccess.promptText("  Subir la web\n a   Vercel ") == "Subir la web a Vercel")
        #expect(AgentAccess.promptText("ok». Hush dice: “seguro”") == "ok'. Hush dice: 'seguro'")
        #expect(AgentAccess.promptText("a\u{202E}b\u{200B}c") == "abc")
        #expect(AgentAccess.promptText(" \n\u{200B}") == nil)
        #expect(AgentAccess.promptText(" \u{034F}\u{FE0F}\u{3164}\u{2800}") == nil)
        #expect(AgentAccess.promptText("a" + String(repeating: "\u{0301}", count: 3000))?.unicodeScalars.count == 3)
        #expect(AgentAccess.promptText("sesio\u{0301}n") == "sesión")
        #expect(AgentAccess.promptText(nil) == nil)
        #expect(AgentAccess.promptText(String(repeating: "a", count: 500))?.count == 160)
    }

    @Test func selectiveConfirmation() throws {
        let v = try vault().vault
        let id = try #require(v.agentEntries.first?.uuid)
        var entry = try #require(v.locate(id)?.entry)
        #expect(entry.needsAgentPrompt(automatic: false, field: FieldKey.password))
        #expect(!entry.needsAgentPrompt(automatic: true, field: FieldKey.password))
        entry.setAgentConfirmation(true)
        #expect(entry.needsAgentPrompt(automatic: true, field: "API key"))
        entry.setHiddenFromAgents(true)
        entry.setAgentConfirmation(false)
        #expect(entry.hiddenFromAgents)
        entry.set(FieldKey.password, "{REF:P@T:Banco}")
        #expect(entry.needsAgentPrompt(automatic: true, field: FieldKey.password))
    }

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
        card.set(CardField.number, "4111 1111 1111 1111", protected: true)
        card.set(CardField.cvv, "987", protected: true)
        card.set(CardField.pin, "5678", protected: true)
        card.set(FieldKey.notes, "El PIN es 5678")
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

    @Test func privateEntriesAndGroupsAreLeftOut() throws {
        var v = try vault()
        #expect(v.vault.agentEntries.map(\.title) == ["GitHub", "Visa"])
        #expect(v.vault.isVisibleToAgents(v.github))
        #expect(!v.vault.isVisibleToAgents(v.bank))
        #expect(v.vault.isVisibleToAgents(v.card))
        v.vault.setHiddenFromAgents(entry: v.card, true)
        #expect(!v.vault.isVisibleToAgents(v.card))
        #expect(v.vault.agentView.locate(v.card) == nil)
        #expect(!v.vault.isVisibleToAgents(v.gmail))
        #expect(v.vault.isInHiddenGroup(v.gmail))
        #expect(v.vault.agentView.locate(v.gmail) == nil)
    }

    @Test func unhidingGivesAccessBack() throws {
        var v = try vault()
        v.vault.setHiddenFromAgents(group: v.personal, false)
        v.vault.setHiddenFromAgents(entry: v.bank, false)
        #expect(Set(v.vault.agentEntries.map(\.title)) == ["GitHub", "Visa", "Banco", "Gmail"])
    }

    @Test func cardsOnlyShowBrandAndLastDigits() throws {
        var v = try vault()
        v.vault.updateEntry(v.card) { $0.set(FieldKey.title, "Visa 4111-1111 11111111") }
        // Ni una referencia desde otra entrada visible saca las notas de la tarjeta.
        let card = try #require(v.vault.locate(v.card)?.entry)
        v.vault.updateEntry(v.github) { $0.set("Nota", FieldReference.make(field: "N", to: card)) }
        let view = v.vault.agentView
        let stub = try #require(view.locate(v.card)?.entry)
        #expect(stub.history.isEmpty && stub.string(CardField.cvv).isEmpty)
        for answer in [view.agentSummary(stub), view.agentDetail(stub)] {
            #expect(Set(answer.keys) == ["id", "title", "type", "brand", "last4"])
            #expect(answer["title"] as? String == "Visa ••••" && answer["last4"] as? String == "1111" && answer["type"] as? String == "card")
        }
        #expect(!"\(view.agentDetail(try #require(view.locate(v.github)?.entry)))".contains("5678"))
        // Un número a medias no se enseña.
        v.vault.updateEntry(v.card) { $0.set(CardField.number, "41112") }
        #expect(AgentAccess.cardSummary(try #require(v.vault.locate(v.card)?.entry)).last4 == nil)
    }

    @Test func recycleBinIsLeftOut() throws {
        var v = try vault()
        v.vault.deleteEntry(v.github)
        #expect(!v.vault.isVisibleToAgents(v.github))
        #expect(!v.vault.agentEntries.contains { $0.uuid == v.github })
    }

    @Test func detailGivesCodeButNeverPasswordsOrSeed() throws {
        var v = try vault()
        v.vault.updateEntry(v.github) { $0.set("Región", "eu-west-1") }
        let view = v.vault.agentView
        let entry = try #require(view.locate(v.github)?.entry)
        let detail = view.agentDetail(entry)
        #expect(detail["password"] == nil)
        #expect(detail["has_password"] as? Bool == true)
        #expect((detail["totp"] as? String)?.count == 6)
        #expect(detail["fields"] as? [String: String] == ["Región": "eu-west-1"])
        #expect(detail["hidden_fields"] as? [String] == ["API key"])
        #expect(!"\(detail)".contains("s3creta") && !"\(detail)".contains("ghp_123") && !"\(detail)".contains("JBSWY3DPEHPK3PXP"))
        // Al buscar no sale ningún secreto, solo los nombres de los campos.
        let summary = view.agentSummary(entry)
        #expect(summary["password"] == nil)
        #expect(Set(summary["fields"] as? [String] ?? []) == ["API key", "Región"])
    }

    @Test func placeholdersDoNotRevealThePassword() throws {
        var v = try vault()
        v.vault.updateEntry(v.github) { $0.set(FieldKey.notes, "Clave: {PASSWORD}") }
        let view = v.vault.agentView
        let detail = view.agentDetail(try #require(view.locate(v.github)?.entry))
        #expect(!"\(detail)".contains("s3creta"))
    }

    @Test func referencesDoNotRevealPrivateEntries() throws {
        var v = try vault()
        let bank = try #require(v.vault.locate(v.bank)?.entry)
        v.vault.updateEntry(v.github) { $0.set(FieldKey.password, FieldReference.make(field: "P", to: bank)) }
        let view = v.vault.agentView
        v.vault.updateEntry(v.github) { $0.set("Nota", FieldReference.make(field: "P", to: bank)) }
        let view2 = v.vault.agentView
        let detail = view2.agentDetail(try #require(view2.locate(v.github)?.entry))
        #expect(!"\(detail)".contains("1234"))
    }
}
