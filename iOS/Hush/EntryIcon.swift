import SwiftUI
import BovedaCore
import KDBXKit

/// Icono de una entrada según su tipo, como en el Mac: la marca de la red en las tarjetas,
/// las iniciales en las identidades y el logo de la web (o la inicial) en el resto.
struct EntryIcon: View {
    @Environment(AppModel.self) private var model
    let entry: KDBX.Entry
    var size: CGFloat = 40

    var body: some View {
        let resolve: (String) -> String = { model.vault?.resolve($0) ?? $0 }
        switch entry.kind {
        case .card:
            CardBadge(brand: FormFill.cardSummary(entry, resolve: resolve).brand, size: size)
        case .identity where !FormFill.fullName(entry, resolve: resolve).isEmpty:
            InitialsBadge(name: FormFill.fullName(entry, resolve: resolve), size: size)
        default:
            EntryAvatar(title: entry.title, icon: model.icon(for: entry), size: size)
        }
    }
}

/// Tarjeta en miniatura con la marca de la red sobre blanco.
struct CardBadge: View {
    let brand: CardBrand?
    var size: CGFloat = 40

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(Color.white)
            .overlay(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).strokeBorder(Theme.borderStrong.opacity(0.6)))
            .overlay { mark.padding(.horizontal, size * 0.12) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var mark: some View {
        let height = size * 0.36
        switch brand {
        case .mastercard?, .maestro?:
            HStack(spacing: -height * 0.42) {
                Circle().fill(Color(red: 0.92, green: 0.0, blue: 0.11))
                Circle().fill(Color(red: 0.97, green: 0.62, blue: 0.11)).opacity(0.92)
            }
            .frame(height: height)
        case .visa?:
            Text(verbatim: "VISA").font(.system(size: height * 0.86, weight: .heavy)).italic()
                .foregroundStyle(Color(red: 0.08, green: 0.2, blue: 0.6)).lineLimit(1).minimumScaleFactor(0.5)
        case .amex?:
            Text(verbatim: "AMEX").font(.system(size: height * 0.66, weight: .heavy))
                .foregroundStyle(Color(red: 0.0, green: 0.44, blue: 0.81)).lineLimit(1).minimumScaleFactor(0.5)
        case let other?:
            Text(verbatim: other.name.uppercased()).font(.system(size: height * 0.6, weight: .bold))
                .foregroundStyle(Color(white: 0.15)).lineLimit(1).minimumScaleFactor(0.5)
        case nil:
            Image(systemName: "creditcard.fill").font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(Color(white: 0.25))
        }
    }
}

/// Iniciales de la persona en un círculo.
struct InitialsBadge: View {
    let name: String
    var size: CGFloat = 40

    private var initials: String {
        let letters = name.split(separator: " ").filter { $0.first?.isLetter == true }.prefix(2).compactMap(\.first)
        return letters.isEmpty ? "•" : String(letters).uppercased()
    }

    var body: some View {
        Text(verbatim: initials)
            .font(.system(size: size * (initials.count > 1 ? 0.36 : 0.44), weight: .semibold))
            .foregroundStyle(Theme.text)
            .frame(width: size, height: size)
            .background(Circle().fill(Theme.fill))
            .accessibilityHidden(true)
    }
}
