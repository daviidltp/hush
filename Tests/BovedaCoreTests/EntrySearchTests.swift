import Foundation
import KDBXKit
import Testing
@testable import BovedaCore

@Suite struct EntrySearchTests {
    private func login(_ title: String, user: String = "", url: String = "", notes: String = "") -> KDBX.Entry {
        var entry = KDBX.Entry.make(title: title)
        entry.set(FieldKey.userName, user)
        entry.set(FieldKey.url, url)
        entry.set(FieldKey.notes, notes)
        entry.set(FieldKey.password, "amazon-secreta", protected: true)
        return entry
    }

    @Test func titlePrefixComesFirst() {
        let entries = [
            login("Correo del trabajo", user: "ana@amazon.com"),
            login("Tienda", url: "https://www.amazon.es"),
            login("Amazon"),
            login("Amazon Prime"),
            login("Lista", notes: "regalo de amazon"),
        ]
        let titles = EntrySearch.rank(entries, query: "amaz").map(\.title)
        #expect(titles == ["Amazon", "Amazon Prime", "Tienda", "Correo del trabajo", "Lista"])
    }

    @Test func ignoresAccentsCaseAndSecrets() {
        let entries = [login("Café Central"), login("Banco")]
        #expect(EntrySearch.rank(entries, query: "CAFE").map(\.title) == ["Café Central"])
        // La contraseña nunca cuenta.
        #expect(EntrySearch.rank(entries, query: "secreta").isEmpty)
    }

    @Test func searchesCardAndIdentityFieldsButNotProtectedOnes() {
        var card = KDBX.Entry.make(title: "Visa")
        card.setKind(.card)
        card.set(CardField.holder, "Lucía Pérez")
        card.set(CardField.number, "4111111111111111", protected: true)
        var identity = KDBX.Entry.make(title: "Personal")
        identity.setKind(.identity)
        identity.set(IdentityField.city, "Málaga")
        identity.set(IdentityField.document, "12345678Z", protected: true)
        let entries = [card, identity]
        #expect(EntrySearch.rank(entries, query: "lucia").map(\.title) == ["Visa"])
        #expect(EntrySearch.rank(entries, query: "malaga").map(\.title) == ["Personal"])
        #expect(EntrySearch.rank(entries, query: "4111").isEmpty)
        #expect(EntrySearch.rank(entries, query: "12345678").isEmpty)
    }

    @Test func skipsProtectedStandardFieldsAndUnmarkedCardSecrets() {
        var login = KDBX.Entry.make(title: "Banco")
        login.set(FieldKey.userName, "usuario-oculto", protected: true)
        var card = KDBX.Entry.make(title: "Visa")
        card.setKind(.card)
        card.set(CardField.cvv, "987")  // importada sin marcar como protegida
        #expect(EntrySearch.rank([login, card], query: "oculto").isEmpty)
        #expect(EntrySearch.rank([login, card], query: "987").isEmpty)
    }

    @Test func everyWordMustMatch() {
        let entries = [login("GitHub", user: "david"), login("GitLab", user: "ana")]
        #expect(EntrySearch.rank(entries, query: "git ana").map(\.title) == ["GitLab"])
        #expect(EntrySearch.rank(entries, query: "  ").isEmpty)
    }
}
