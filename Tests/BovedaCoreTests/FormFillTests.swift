import Foundation
import KDBXKit
import Testing
@testable import BovedaCore

@Suite struct FormFillTests {
    @Test func expiryFormats() {
        for text in ["03/29", "3/2029", "03-29", "0329", "2029-03", "03 / 2029"] {
            let expiry = FormDates.expiry(text)
            #expect(expiry?.month == "03" && expiry?.year == "2029", "\(text)")
        }
        #expect(FormDates.expiry("13/29") == nil)
        #expect(FormDates.expiry("") == nil)
    }

    @Test func birthDateFormats() {
        for text in ["15/04/1990", "15-4-1990", "1990-04-15", "15.04.90"] {
            let date = FormDates.birthDate(text)
            #expect(date?.day == "15" && date?.month == "04" && date?.year == "1990", "\(text)")
        }
        #expect(FormDates.birthDate("32/01/1990") == nil)
        #expect(FormDates.birthDate("1990") == nil)
    }

    @Test func brandsFromNumber() {
        #expect(CardBrand.detect("4111 1111 1111 1111") == .visa)
        #expect(CardBrand.detect("5555555555554444") == .mastercard)
        #expect(CardBrand.detect("2223003122003222") == .mastercard)
        #expect(CardBrand.detect("378282246310005") == .amex)
        #expect(CardBrand.detect("6011111111111117") == .discover)
        #expect(CardBrand.detect("3530111333300000") == .jcb)
        #expect(CardBrand.detect("6759649826438453") == .maestro)
        #expect(CardBrand.detect("") == nil)
    }

    @Test func cardValuesForTheExtension() {
        var entry = KDBX.Entry.make(title: "Visa")
        entry.setKind(.card)
        entry.set(CardField.holder, "Ana García")
        entry.set(CardField.number, "4111 1111 1111 1111", protected: true)
        entry.set(CardField.expiry, "3/29")
        entry.set(CardField.cvv, "123", protected: true)
        let values = FormFill.card(entry)
        #expect(values["cc-number"] == "4111111111111111")
        #expect(values["cc-exp-month"] == "03" && values["cc-exp-year"] == "2029")
        #expect(values["cc-csc"] == "123" && values["cc-name"] == "Ana García" && values["cc-type"] == "Visa")
        let summary = FormFill.cardSummary(entry)
        #expect(summary.brand == .visa && summary.last4 == "1111")
    }

    @Test func identityValuesForTheExtension() {
        var entry = KDBX.Entry.make(title: "Personal")
        entry.setKind(.identity)
        entry.set(IdentityField.firstName, "Ana")
        entry.set(IdentityField.lastName, "García Pérez")
        entry.set(IdentityField.email, "ana@correo.es")
        entry.set(IdentityField.document, "12345678Z", protected: true)
        entry.set(IdentityField.birthDate, "15/04/1990")
        entry.set(IdentityField.street, "Calle Mayor 5")
        entry.set(IdentityField.streetExtra, "3º B")
        entry.set(IdentityField.postalCode, "28013")
        entry.set(IdentityField.city, "Madrid")
        entry.set(IdentityField.province, "Madrid")
        entry.set(IdentityField.country, "España")
        let values = FormFill.identity(entry)
        #expect(values["name"] == "Ana García Pérez" && values["given-name"] == "Ana")
        #expect(values["street-address"] == "Calle Mayor 5, 3º B" && values["postal-code"] == "28013")
        #expect(values["bday"] == "1990-04-15" && values["document"] == "12345678Z")
        #expect(values["tel"] == nil)
        #expect(entry.identitySubtitle() == "Ana García Pérez")
        #expect(entry.postalAddress() == "Calle Mayor 5, 3º B\n28013 Madrid\nEspaña")
    }

    @Test func identityDraftSavesProtectedDocumentAndTakesTheName() {
        var draft = EntryDraft(entry: KDBX.Entry.make(title: ""), groupID: UUID(), isNew: true)
        draft.kind = .identity
        draft.details[IdentityField.firstName] = "Ana"
        draft.details[IdentityField.lastName] = "García"
        draft.details[IdentityField.document] = "12345678Z"
        draft.details[IdentityField.email] = "ana@correo.es"
        let entry = draft.apply(to: draft.original)
        #expect(entry.kind == .identity && entry.title == "Ana García")
        #expect(entry.isProtected(IdentityField.document) && !entry.isProtected(IdentityField.email))
        #expect(entry.string(CardField.number).isEmpty)

        let reopened = EntryDraft(entry: entry, groupID: UUID(), isNew: false)
        #expect(reopened.kind == .identity && reopened.details[IdentityField.document] == "12345678Z")
        #expect(reopened.customFields.isEmpty)
    }

    /// Las identidades son campos normales de KDBX: KeePassXC los lee (si está instalado).
    @Test func keepassxcReadsIdentityFields() throws {
        let cli = "/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli"
        guard FileManager.default.isExecutableFile(atPath: cli) else { return }
        let dir = try VaultTests.tempDir()
        var vault = try VaultTests.makeVault(in: dir)
        let id = try #require(vault.root.entries.first?.uuid)
        vault.updateEntry(id) {
            $0.setKind(.identity)
            $0.set(IdentityField.city, "Madrid")
            $0.set(IdentityField.document, "12345678Z", protected: true)
        }
        try vault.save(backups: BackupStore(directory: dir.appendingPathComponent("copias")))

        let process = Process()
        process.executableURL = URL(fileURLWithPath: cli)
        process.arguments = ["show", "-s", "-a", "Ciudad", "-a", "DNI/NIE", vault.url.path, "GitHub"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        input.fileHandleForWriting.write(Data("prueba\n".utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(process.terminationStatus == 0)
        #expect(text.contains("Madrid") && text.contains("12345678Z"))
    }
}
