import BovedaCore
import KDBXKit
import SwiftUI

/// Las categorías de la barra lateral del Mac: todas, favoritos, cada tipo de entrada, 2FA y la papelera.
enum EntryCategory: Hashable, CaseIterable {
    case all, favorites, logins, cards, identities, notes, twoFactor, trash

    var title: String {
        switch self {
        case .all: return "Todas"
        case .favorites: return "Favoritos"
        case .logins: return "Inicios de sesión"
        case .cards: return "Tarjetas"
        case .identities: return "Identidades"
        case .notes: return "Notas seguras"
        case .twoFactor: return "Códigos 2FA"
        case .trash: return "Papelera"
        }
    }

    /// Nombre corto para las píldoras.
    var shortTitle: String {
        switch self {
        case .logins: return "Contraseñas"
        case .notes: return "Notas"
        case .twoFactor: return "2FA"
        default: return title
        }
    }

    var symbol: String {
        switch self {
        case .all: return "square.stack.3d.up.fill"
        case .favorites: return "star.fill"
        case .logins: return "key.horizontal.fill"
        case .cards: return "creditcard.fill"
        case .identities: return "person.text.rectangle.fill"
        case .notes: return "doc.text.fill"
        case .twoFactor: return "clock.badge.checkmark.fill"
        case .trash: return "trash.fill"
        }
    }

    var tint: Color {
        switch self {
        case .all: return Theme.iconBlue
        case .favorites: return Theme.star
        case .logins: return Theme.iconPurple
        case .cards: return Theme.iconGreen
        case .identities: return Theme.iconOrange
        case .notes: return Theme.iconAmber
        case .twoFactor: return Theme.iconPink
        case .trash: return Theme.textTertiary
        }
    }

    /// Tipo con el que se crea una entrada nueva desde esta categoría.
    var kind: EntryKind? {
        switch self {
        case .logins: return .login
        case .cards: return .card
        case .identities: return .identity
        case .notes: return .note
        default: return nil
        }
    }

    var emptyTitle: String {
        switch self {
        case .favorites: return "Sin favoritos"
        case .trash: return "Papelera vacía"
        case .cards: return "Sin tarjetas"
        case .identities: return "Sin identidades"
        case .notes: return "Sin notas seguras"
        case .twoFactor: return "Sin códigos 2FA"
        default: return "No hay entradas"
        }
    }

    var emptyMessage: String {
        switch self {
        case .favorites: return "Marca una entrada con la estrella para verla aquí."
        case .trash: return ""
        case .twoFactor: return "Añade un código 2FA a una contraseña para verlo aquí."
        default: return "Pulsa + para crear la primera."
        }
    }

    func contains(_ entry: KDBX.Entry) -> Bool {
        switch self {
        case .all, .trash: return true
        case .favorites: return entry.isFavorite
        case .logins: return entry.kind == .login
        case .cards: return entry.kind == .card
        case .identities: return entry.kind == .identity
        case .notes: return entry.kind == .note
        case .twoFactor: return TOTP.from(entry) != nil
        }
    }

    /// Las que van debajo de «Todas» en las listas (sin la papelera, que va al final si la base la tiene).
    static let browsable: [EntryCategory] = [.favorites, .logins, .cards, .identities, .notes, .twoFactor]
}

extension AppModel {
    func entries(in category: EntryCategory) -> [KDBX.Entry] {
        _ = version
        if category == .trash {
            guard let bin = vault?.recycleBinUUID, vault?.root.group(bin) != nil else { return [] }
            return entries(in: bin)
        }
        return entries(in: nil).filter(category.contains)
    }

    /// La base tiene papelera (aunque esté vacía).
    var hasTrash: Bool {
        _ = version
        guard let bin = vault?.recycleBinUUID else { return false }
        return vault?.root.group(bin) != nil
    }
}

/// Una categoría a pantalla completa (desde las carpetas o la búsqueda).
struct CategoryScreen: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    let category: EntryCategory
    @State private var editing: EntryDraft?

    var body: some View {
        let entries = model.entries(in: category)
        List {
            ForEach(entries, id: \.uuid) { entry in
                NavigationLink(value: entry.uuid) { EntryRow(entry: entry) }
                    .rowStyle()
                    .entryActions(entry, editing: $editing)
            }
            if entries.isEmpty {
                ContentUnavailableView(category.emptyTitle, systemImage: category.symbol.replacingOccurrences(of: ".fill", with: ""),
                                       description: Text(category.emptyMessage))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .padding(.top, 60)
            }
        }
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 12, for: .scrollContent)
        .contentMargins(.bottom, AddEntryButton.clearance, for: .scrollContent)
        .background(HushBackground())
        .animation(reduceMotion ? nil : Theme.spring, value: entries.map(\.uuid))
        .navigationTitle(category.title)
        .overlay(alignment: .bottomTrailing) {
            if category != .trash { AddEntryButton { newEntry() } }
        }
        .sheet(item: $editing) { EntryEditorView(draft: $0) }
    }

    private func newEntry() {
        guard let vault = model.vault else { return }
        var draft = EntryDraft(entry: .make(title: ""), groupID: vault.root.uuid, isNew: true)
        if let kind = category.kind { draft.kind = kind }
        editing = draft
    }
}

/// Cuadrícula de categorías de la búsqueda vacía: icono en un círculo de color, número y nombre.
struct CategoryGrid: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppModel.self) private var model
    let categories: [EntryCategory]
    /// Botones y no enlaces: dentro de una lista, un enlace pinta su flecha al lado de cada tarjeta.
    @Binding var selection: EntryCategory?

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 12) {
            ForEach(categories, id: \.self) { category in
                Button { selection = category } label: { tile(category) }
                    .buttonStyle(TilePressStyle())
                    .accessibilityAddTraits(.isLink)
            }
        }
    }

    private func tile(_ category: EntryCategory) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Image(systemName: category.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(category.tint))
                Spacer(minLength: 0)
                Text("\(model.entries(in: category).count)")
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.text)
            }
            Text(category.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.text)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .minimumScaleFactor(0.85)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radius + 4, style: .continuous).fill(Theme.backgroundSubtle))
        .surfaceOutline(Theme.radius + 4)
        .contentShape(RoundedRectangle(cornerRadius: Theme.radius + 4, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(category.title), \(model.entries(in: category).count)")
    }
}

/// Botón flotante de añadir, abajo a la derecha y por encima de la barra de pestañas.
struct AddEntryButton: View {
    let action: () -> Void
    /// Espacio al final de las listas para que el botón no tape la última fila.
    static let clearance: CGFloat = 64

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Theme.onPrimary)
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.circle)
        .tint(Theme.primary)
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        .padding(.trailing, Theme.gutter + 4)
        .padding(.bottom, 12)
        .accessibilityLabel("Nueva entrada")
    }
}

/// Píldoras de categorías de la raíz en «Carpetas»: «Todas» deja ver las carpetas; las demás filtran.
struct CategoryChips: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: EntryCategory

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach([EntryCategory.all] + EntryCategory.browsable, id: \.self) { category in
                    FilterChip(title: category.shortTitle, symbol: category.symbol, tint: category.tint, selected: selection == category) {
                        withAnimation(reduceMotion ? nil : Theme.spring) { selection = category }
                    }
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }
}
