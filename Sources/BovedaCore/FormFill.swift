import Foundation
import KDBXKit

// MARK: - Marca de la tarjeta

/// Red de la tarjeta, deducida de sus primeras cifras (rangos IIN públicos).
public enum CardBrand: String, Sendable {
    case visa, mastercard, amex, discover, diners, jcb, unionpay, maestro

    public static func detect(_ number: String) -> CardBrand? {
        let digits = number.filter(\.isNumber)
        func prefix(_ count: Int) -> Int? { digits.count >= count ? Int(digits.prefix(count)) : nil }
        if digits.hasPrefix("4") { return .visa }
        if digits.hasPrefix("34") || digits.hasPrefix("37") { return .amex }
        if let two = prefix(2), (51...55).contains(two) { return .mastercard }
        if let four = prefix(4), (2221...2720).contains(four) { return .mastercard }
        if digits.hasPrefix("6011") || digits.hasPrefix("65") { return .discover }
        if let three = prefix(3), (644...649).contains(three) { return .discover }
        if digits.hasPrefix("36") || digits.hasPrefix("38") || digits.hasPrefix("39") { return .diners }
        if let three = prefix(3), (300...305).contains(three) { return .diners }
        if let four = prefix(4), (3528...3589).contains(four) { return .jcb }
        if digits.hasPrefix("62") { return .unionpay }
        if ["50", "56", "57", "58", "63", "67"].contains(where: digits.hasPrefix) { return .maestro }
        return nil
    }

    public var name: String {
        switch self {
        case .visa: return "Visa"
        case .mastercard: return "Mastercard"
        case .amex: return "American Express"
        case .discover: return "Discover"
        case .diners: return "Diners Club"
        case .jcb: return "JCB"
        case .unionpay: return "UnionPay"
        case .maestro: return "Maestro"
        }
    }
}

// MARK: - Fechas escritas a mano

public enum FormDates {
    /// «03/29», «3/2029», «03-29», «0329» o «2029-03» → mes con dos cifras y año con cuatro.
    public static func expiry(_ text: String) -> (month: String, year: String)? {
        let parts = text.split(whereSeparator: { !$0.isNumber }).map(String.init)
        var month: Int?, year: Int?
        if parts.count >= 2 {
            if parts[0].count == 4 { year = Int(parts[0]); month = Int(parts[1]) } else { month = Int(parts[0]); year = Int(parts[1]) }
        } else if let only = parts.first, only.count == 4 || only.count == 6 {
            month = Int(only.prefix(2))
            year = Int(only.dropFirst(2))
        }
        guard let month, let year, (1...12).contains(month) else { return nil }
        let full = year < 100 ? 2000 + year : year
        guard (2000...2099).contains(full) else { return nil }
        return (String(format: "%02d", month), String(full))
    }

    /// «15/04/1990», «15-4-1990», «1990-04-15» o «15.04.90» → día, mes y año (año con cuatro cifras).
    public static func birthDate(_ text: String) -> (day: String, month: String, year: String)? {
        let parts = text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let yearFirst = text.split(whereSeparator: { !$0.isNumber }).first?.count == 4
        let day = yearFirst ? parts[2] : parts[0], month = parts[1]
        var year = yearFirst ? parts[0] : parts[2]
        if year < 100 { year += year > (Calendar.current.component(.year, from: Date()) % 100) ? 1900 : 2000 }
        guard (1...31).contains(day), (1...12).contains(month), (1900...2100).contains(year) else { return nil }
        return (String(format: "%02d", day), String(format: "%02d", month), String(year))
    }
}

// MARK: - Lo que recibe la extensión al rellenar un formulario

/// Valores con los nombres de `autocomplete` de HTML (los que entiende la extensión), más `document` (DNI/NIE).
/// Se piden a Hush solo cuando eliges la tarjeta o la identidad en la lista.
public enum FormFill {
    public static func card(_ entry: KDBX.Entry, resolve: (String) -> String = { $0 }) -> [String: String] {
        func value(_ key: String) -> String { resolve(entry.string(key)).trimmingCharacters(in: .whitespaces) }
        var values: [String: String] = [
            "cc-name": value(CardField.holder),
            "cc-number": value(CardField.number).filter(\.isNumber),
            "cc-csc": value(CardField.cvv),
        ]
        if let expiry = FormDates.expiry(value(CardField.expiry)) {
            values["cc-exp-month"] = expiry.month
            values["cc-exp-year"] = expiry.year
        }
        if let brand = CardBrand.detect(values["cc-number"] ?? "") { values["cc-type"] = brand.name }
        return values.filter { !$0.value.isEmpty }
    }

    public static func identity(_ entry: KDBX.Entry, resolve: (String) -> String = { $0 }) -> [String: String] {
        func value(_ key: String) -> String { resolve(entry.string(key)).trimmingCharacters(in: .whitespaces) }
        let given = value(IdentityField.firstName), family = value(IdentityField.lastName)
        var values: [String: String] = [
            "given-name": given,
            "family-name": family,
            "name": [given, family].filter { !$0.isEmpty }.joined(separator: " "),
            "email": value(IdentityField.email),
            "tel": value(IdentityField.phone),
            "document": value(IdentityField.document),
            "address-line1": value(IdentityField.street),
            "address-line2": value(IdentityField.streetExtra),
            "street-address": [value(IdentityField.street), value(IdentityField.streetExtra)].filter { !$0.isEmpty }.joined(separator: ", "),
            "postal-code": value(IdentityField.postalCode),
            "address-level2": value(IdentityField.city),
            "address-level1": value(IdentityField.province),
            "country-name": value(IdentityField.country),
            "organization": value(IdentityField.company),
        ]
        if let birth = FormDates.birthDate(value(IdentityField.birthDate)) {
            values["bday-day"] = birth.day
            values["bday-month"] = birth.month
            values["bday-year"] = birth.year
            values["bday"] = "\(birth.year)-\(birth.month)-\(birth.day)"
        }
        return values.filter { !$0.value.isEmpty }
    }

    /// Lo que se ve de una tarjeta en la lista antes de elegirla: la marca y las últimas cuatro cifras.
    public static func cardSummary(_ entry: KDBX.Entry, resolve: (String) -> String = { $0 }) -> (brand: CardBrand?, last4: String) {
        let digits = resolve(entry.string(CardField.number)).filter(\.isNumber)
        return (CardBrand.detect(digits), digits.count >= 4 ? String(digits.suffix(4)) : "")
    }

    /// Nombre completo de una identidad («Ana García»), vacío si no tiene.
    public static func fullName(_ entry: KDBX.Entry, resolve: (String) -> String = { $0 }) -> String {
        [IdentityField.firstName, IdentityField.lastName].map { resolve(entry.string($0)).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }
}

public extension KDBX.Entry {
    /// Segunda línea de una identidad en las listas: el nombre (si el título es otro) o el correo.
    func identitySubtitle(resolve: (String) -> String = { $0 }) -> String {
        let name = FormFill.fullName(self, resolve: resolve)
        let email = resolve(string(IdentityField.email)).trimmingCharacters(in: .whitespaces)
        let city = resolve(string(IdentityField.city)).trimmingCharacters(in: .whitespaces)
        return [name, email, city].first { !$0.isEmpty && $0 != title } ?? L("Identidad")
    }

    /// Dirección postal en líneas, lista para pegar («Calle Mayor 5, 3º B / 28013 Madrid / Madrid, España»).
    func postalAddress(resolve: (String) -> String = { $0 }) -> String {
        func value(_ key: String) -> String { resolve(self.string(key)).trimmingCharacters(in: .whitespaces) }
        func line(_ parts: [String], _ separator: String) -> String { parts.filter { !$0.isEmpty }.joined(separator: separator) }
        let city = value(IdentityField.city), province = value(IdentityField.province)
        return [
            line([value(IdentityField.street), value(IdentityField.streetExtra)], ", "),
            line([value(IdentityField.postalCode), city], " "),
            line([province == city ? "" : province, value(IdentityField.country)], ", "),
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
