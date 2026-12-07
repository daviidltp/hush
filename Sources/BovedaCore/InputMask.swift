import Foundation

/// Formato al escribir en el iPhone: la barra de las fechas y los espacios del número de tarjeta salen solos.
/// El separador se pone al teclear la cifra siguiente, así que borrar funciona sin atascarse en la barra.
public enum InputMask {
    /// «0830» → «08/30».
    public static func expiry(_ text: String) -> String { group(text, sizes: [2, 2], separator: "/") }

    /// «15041990» → «15/04/1990».
    public static func birthDate(_ text: String) -> String { group(text, sizes: [2, 2, 4], separator: "/") }

    /// «4111111111111111» → «4111 1111 1111 1111» (hasta 19 cifras).
    public static func cardNumber(_ text: String) -> String { group(text, sizes: [4, 4, 4, 4, 3], separator: " ") }

    private static func group(_ text: String, sizes: [Int], separator: String) -> String {
        var digits = Substring(text.filter(\.isASCIIDigit))
        var parts: [Substring] = []
        for size in sizes where !digits.isEmpty {
            parts.append(digits.prefix(size))
            digits = digits.dropFirst(size)
        }
        return parts.joined(separator: separator)
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
