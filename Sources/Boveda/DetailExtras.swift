import AppKit
import BovedaCore
import KDBXKit
import SwiftUI

// MARK: - Tarjeta

/// Tarjeta de crédito: un dibujo de la tarjeta y debajo cada dato con su botón de copiar.
struct CardDetail: View {
    @Environment(AppModel.self) private var model
    let entry: KDBX.Entry

    private func field(_ key: String) -> String { model.resolved(entry.string(key)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CardArt(holder: field(CardField.holder), number: field(CardField.number), expiry: field(CardField.expiry),
                    cvv: field(CardField.cvv), title: entry.title)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            VStack(spacing: 0) {
                PasswordRow(password: field(CardField.number), label: L("Número"), showStrength: false)
                FieldRow(label: L("Titular"), value: field(CardField.holder), copyLabel: L("Titular"))
                FieldRow(label: L("Caducidad"), value: field(CardField.expiry), copyLabel: L("Caducidad"))
                PasswordRow(password: field(CardField.cvv), label: "CVV", showStrength: false)
                if !field(CardField.pin).isEmpty { PasswordRow(password: field(CardField.pin), label: "PIN", showStrength: false) }
            }
            .card()
        }
    }
}

/// Dibujo de la tarjeta. El ojo enseña el número entero y el CVV sobre la propia tarjeta.
struct CardArt: View {
    let holder: String
    let number: String
    let expiry: String
    var cvv = ""
    let title: String
    @State private var reveal = false

    /// Número en bloques, como va impreso (American Express: 4-6-5).
    private var shownNumber: String {
        let digits = Array(number.filter(\.isNumber))
        guard reveal, !digits.isEmpty else {
            return "••••  ••••  ••••  " + (digits.count >= 4 ? String(digits.suffix(4)) : "••••")
        }
        let blocks = CardBrand.detect(number) == .amex ? [4, 6, 5] : Array(repeating: 4, count: (digits.count + 3) / 4)
        var parts: [String] = [], index = 0
        for size in blocks where index < digits.count {
            parts.append(String(digits[index..<min(index + size, digits.count)]))
            index += size
        }
        if index < digits.count { parts.append(String(digits[index...])) }
        return parts.joined(separator: "  ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Text(title.isEmpty ? L("Tarjeta") : title).font(.ui(13, .semibold)).lineLimit(1)
                Spacer()
                if let brand = CardBrand.detect(number) { CardBrandMark(brand: brand, height: 22, onDark: true) }
            }
            Spacer()
            HStack(spacing: 8) {
                Text(shownNumber)
                    .font(.mono(17, .medium))
                    .tracking(1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .textSelection(.enabled)
                    .contentTransition(.numericText())
                Spacer(minLength: 0)
                if !number.isEmpty || !cvv.isEmpty {
                    Button { withAnimation(.snappy) { reveal.toggle() } } label: {
                        Image(systemName: reveal ? "eye.slash" : "eye")
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(.white.opacity(0.12)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(reveal ? L("Ocultar") : L("Mostrar"))
                    .accessibilityLabel(reveal ? L("Ocultar") : L("Mostrar"))
                }
            }
            Spacer().frame(height: 16)
            HStack(alignment: .bottom, spacing: 18) {
                cardValue(L("Titular"), holder.isEmpty ? " " : holder.uppercased(), mono: false)
                Spacer(minLength: 0)
                if !expiry.isEmpty { cardValue(L("Caduca"), expiry) }
                if !cvv.isEmpty { cardValue("CVV", reveal ? cvv : String(repeating: "•", count: min(max(cvv.count, 3), 4))) }
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(width: 340, height: 214)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [Theme.dynamic(light: 0x2A2A2A, dark: 0x3C3C3C), Theme.dynamic(light: 0x080808, dark: 0x262626)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.1)))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    }

    private func cardValue(_ label: String, _ value: String, mono: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased()).font(.ui(8.5, .semibold)).tracking(0.6).opacity(0.55)
            Text(value).font(mono ? .mono(12, .medium) : .ui(11, .medium)).lineLimit(1).opacity(0.9)
        }
    }
}

// MARK: - Marca e iconos de tarjeta e identidad

/// Logotipo de la red dibujado con sus formas y colores: los círculos de Mastercard y Maestro, la caja azul de
/// American Express, las tres franjas de JCB y UnionPay… Sobre la tarjeta oscura, los que son solo texto van en blanco.
struct CardBrandMark: View {
    let brand: CardBrand
    var height: CGFloat = 14
    var onDark = false

    var body: some View {
        mark.accessibilityElement().accessibilityLabel(brand.name)
    }

    @ViewBuilder private var mark: some View {
        switch brand {
        case .mastercard:
            Circles(left: Color(hex: 0xEB001B), right: Color(hex: 0xF79E1B), overlap: Color(hex: 0xFF5F00), height: height)
        case .maestro:
            Circles(left: Color(hex: 0xEB001B), right: Color(hex: 0x00A2E5), overlap: Color(hex: 0x7375CF), height: height)
        case .visa:
            Text(verbatim: "VISA")
                .font(.system(size: height * 0.82, weight: .black)).italic()
                .tracking(-0.3)
                .foregroundStyle(onDark ? .white : Color(hex: 0x1A1F71))
                .fixedSize()
        case .amex:
            VStack(spacing: -height * 0.06) {
                if compact { Text(verbatim: "AMEX") } else { Text(verbatim: "AMERICAN"); Text(verbatim: "EXPRESS") }
            }
            .font(.system(size: height * (compact ? 0.38 : 0.27), weight: .black))
            .foregroundStyle(.white)
            .fixedSize()
            .frame(width: height * 1.25, height: height * 1.25)
            .background(RoundedRectangle(cornerRadius: height * 0.12).fill(Color(hex: 0x016FD0)))
        case .discover where compact:
            discoverDot.frame(width: height, height: height)
        case .discover:
            HStack(spacing: 0) {
                Text(verbatim: "DISC")
                discoverDot.frame(width: height * 0.5, height: height * 0.5)
                Text(verbatim: "VER")
            }
            .font(.system(size: height * 0.5, weight: .heavy))
            .foregroundStyle(onDark ? .white : Color(hex: 0x231F20))
            .fixedSize()
        case .diners:
            HStack(spacing: height * 0.15) {
                ZStack {
                    Circle().strokeBorder(onDark ? .white : Color(hex: 0x0079BE), lineWidth: height * 0.09)
                    Capsule().fill(onDark ? .white : Color(hex: 0x0079BE)).frame(width: height * 0.09, height: height * 0.5)
                }
                .frame(width: height * 0.8, height: height * 0.8)
                if !compact { Text(verbatim: "Diners Club").font(.system(size: height * 0.42, weight: .semibold))
                    .foregroundStyle(onDark ? .white : Color(hex: 0x0079BE)) }
            }
            .fixedSize()
        case .jcb:
            Stripes(colors: [Color(hex: 0x0E4C96), Color(hex: 0xE21836), Color(hex: 0x009F3C)], letters: ["J", "C", "B"], height: height, slant: 0)
        case .unionpay:
            Stripes(colors: [Color(hex: 0xE21836), Color(hex: 0x00447C), Color(hex: 0x007B84)], letters: ["", "", ""], height: height, slant: height * 0.18)
                .overlay(Text(verbatim: "UnionPay").font(.system(size: height * 0.3, weight: .heavy)).italic().foregroundStyle(.white).fixedSize())
        }
    }

    /// En los iconos pequeños de las listas, las marcas largas se quedan solo con su símbolo.
    private var compact: Bool { height < 14 }

    private var discoverDot: some View {
        Circle().fill(LinearGradient(colors: [Color(hex: 0xF9A021), Color(hex: 0xE6501B)], startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    /// Dos círculos que se cruzan (Mastercard y Maestro).
    private struct Circles: View {
        let left: Color, right: Color, overlap: Color
        let height: CGFloat

        var body: some View {
            let shift = height * 0.62
            ZStack {
                Circle().fill(left).offset(x: -shift / 2)
                Circle().fill(right).offset(x: shift / 2)
                Circle().fill(overlap).offset(x: shift / 2)
                    .mask(Circle().offset(x: -shift / 2))
            }
            .frame(width: height + shift, height: height)
        }
    }

    /// Franjas verticales de color con una letra en cada una (JCB y UnionPay).
    private struct Stripes: View {
        let colors: [Color]
        let letters: [String]
        let height: CGFloat
        let slant: CGFloat

        var body: some View {
            HStack(spacing: height * 0.06) {
                ForEach(colors.indices, id: \.self) { index in
                    RoundedRectangle(cornerRadius: height * 0.12)
                        .fill(colors[index])
                        .overlay(Text(verbatim: letters[index]).font(.system(size: height * 0.52, weight: .heavy)).italic().foregroundStyle(.white))
                        .frame(width: height * 0.42, height: height)
                        .transformEffect(CGAffineTransform(a: 1, b: 0, c: -slant / height, d: 1, tx: slant / 2, ty: 0))
                }
            }
            .fixedSize()
        }
    }
}

/// Icono de una tarjeta en las listas: una tarjeta en miniatura con la marca de la red.
struct CardTile: View {
    let brand: CardBrand?
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(Color.white)
            .overlay(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).strokeBorder(Theme.border))
            .overlay {
                if let brand {
                    CardBrandMark(brand: brand, height: size * 0.36)
                        .padding(.horizontal, size * 0.12)
                } else {
                    Image(systemName: "creditcard.fill")
                        .font(.system(size: size * 0.42, weight: .medium))
                        .foregroundStyle(Color(white: 0.25))
                }
            }
            .frame(width: size, height: size)
    }
}

/// Icono de una identidad: las iniciales de la persona en un círculo.
struct IdentityAvatar: View {
    let name: String
    var size: CGFloat = 28

    private var initials: String {
        let words = name.split(separator: " ").filter { $0.first?.isLetter == true }
        let letters = words.prefix(2).compactMap(\.first)
        return letters.isEmpty ? "•" : String(letters).uppercased()
    }

    var body: some View {
        Text(initials)
            .font(.ui(size * (initials.count > 1 ? 0.36 : 0.44), .semibold))
            .foregroundStyle(Theme.text)
            .frame(width: size, height: size)
            .background(Circle().fill(Theme.fill))
            .overlay(Circle().strokeBorder(Theme.border))
    }
}

// MARK: - Identidad

/// Identidad: quién es, cómo contactar y la dirección, cada dato con su botón de copiar.
struct IdentityDetail: View {
    @Environment(AppModel.self) private var model
    let entry: KDBX.Entry

    private func field(_ key: String) -> String { model.resolved(entry.string(key)).trimmingCharacters(in: .whitespaces) }

    var body: some View {
        let name = FormFill.fullName(entry, resolve: model.resolved)
        let address = entry.postalAddress(resolve: model.resolved)
        VStack(alignment: .leading, spacing: 20) {
            VStack(spacing: 0) {
                FieldRow(label: L("Nombre completo"), value: name, copyLabel: L("Nombre"))
                if !field(IdentityField.document).isEmpty {
                    PasswordRow(password: field(IdentityField.document), label: L("DNI/NIE"), showStrength: false)
                }
                if !field(IdentityField.birthDate).isEmpty {
                    FieldRow(label: L("Fecha de nacimiento"), value: field(IdentityField.birthDate), copyLabel: L("Fecha de nacimiento"))
                }
                if !field(IdentityField.company).isEmpty {
                    FieldRow(label: L("Empresa"), value: field(IdentityField.company), copyLabel: L("Empresa"))
                }
            }
            .card()

            if !field(IdentityField.email).isEmpty || !field(IdentityField.phone).isEmpty {
                SectionLabel(L("Contacto"))
                VStack(spacing: 0) {
                    if !field(IdentityField.email).isEmpty {
                        FieldRow(label: L("Email"), value: field(IdentityField.email), copyLabel: L("Email"))
                    }
                    if !field(IdentityField.phone).isEmpty {
                        FieldRow(label: L("Teléfono"), value: field(IdentityField.phone), copyLabel: L("Teléfono"))
                    }
                }
                .card()
            }

            if !address.isEmpty {
                SectionLabel(L("Dirección"))
                FieldRow(label: L("Dirección postal"), value: address, copyLabel: L("Dirección"))
                    .card()
            }
        }
    }
}

// MARK: - Notas con formato

/// Notas con Markdown sencillo: títulos (#), listas (- o *), casillas (- [ ] / - [x]), **negrita**, *cursiva*, `código` y enlaces.
struct MarkdownNotes: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                lineView(line)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func lineView(_ line: String) -> some View {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            Spacer().frame(height: 4)
        } else if let level = heading(trimmed) {
            inline(String(trimmed.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces))
                .font(.ui(level == 1 ? 17 : level == 2 ? 15 : 13, .semibold))
                .padding(.top, 4)
        } else if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: trimmed.hasPrefix("- [ ] ") ? "square" : "checkmark.square.fill")
                    .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                inline(String(trimmed.dropFirst(6))).font(.ui(13))
            }
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•").foregroundStyle(Theme.textSecondary)
                inline(String(trimmed.dropFirst(2))).font(.ui(13))
            }
            .padding(.leading, CGFloat(line.prefix { $0 == " " }.count / 2) * 12)
        } else if trimmed.hasPrefix("> ") {
            inline(String(trimmed.dropFirst(2)))
                .font(.ui(13))
                .foregroundStyle(Theme.textSecondary)
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.borderStrong).frame(width: 2) }
        } else {
            inline(line).font(.ui(13))
        }
    }

    private func heading(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...3).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return hashes
    }

    private func inline(_ text: String) -> Text {
        if let attributed = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(attributed)
        }
        return Text(text)
    }
}

// MARK: - Varias seleccionadas

struct MultiSelectionView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let ids = model.selectedIDs
        let entries = ids.compactMap { model.vault?.locate($0)?.entry }
        let allFavorite = entries.allSatisfy(\.isFavorite)
        VStack(spacing: 18) {
            ZStack {
                ForEach(Array(entries.prefix(3).enumerated().reversed()), id: \.offset) { offset, entry in
                    EntryIcon(entry: entry, size: 48)
                        .rotationEffect(.degrees(Double(offset) * 8 - 8))
                        .offset(x: CGFloat(offset) * 14 - 14)
                }
            }
            .frame(height: 60)
            VStack(spacing: 4) {
                Text("\(ids.count) entradas seleccionadas").font(.ui(17, .semibold))
                Text("⌘ clic para añadir o quitar · ⇧ clic para elegir un rango").font(.ui(12)).foregroundStyle(Theme.textTertiary)
            }
            VStack(spacing: 8) {
                if let root = model.root {
                    Menu {
                        ForEach(root.flattened(excluding: model.vault?.excludedFromBrowsing ?? []), id: \.group.uuid) { item in
                            Button(String(repeating: "   ", count: item.level) + item.group.displayName) { model.moveSelection(to: item.group.uuid) }
                        }
                    } label: {
                        Label("Mover a…", systemImage: "folder").frame(maxWidth: .infinity)
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(GButtonStyle(kind: .secondary))
                }
                Button { model.setFavorite(!allFavorite, for: ids) } label: {
                    Label(allFavorite ? "Quitar de favoritos" : "Añadir a favoritos", systemImage: allFavorite ? "star.slash" : "star")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(GButtonStyle(kind: .secondary))
                Button { model.export(only: Set(ids), withAttachments: false) } label: {
                    Label("Exportar a CSV…", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }
                .buttonStyle(GButtonStyle(kind: .secondary))
                Button(role: .destructive) { model.deleteSelection() } label: {
                    Label(model.deleteTitle(for: ids), systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(GButtonStyle(kind: .danger))
            }
            .frame(width: 240)
            Button("Quitar la selección") { model.selectedEntryID = ids.first }
                .buttonStyle(.plain)
                .font(.ui(12))
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Ventana aparte

struct PopOutTarget: Codable, Hashable {
    let entryID: UUID
    let vault: URL
}

struct PopOutButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    let entryID: UUID

    var body: some View {
        IconButton(symbol: "macwindow.on.rectangle", help: L("Abrir en otra ventana (⌥⌘O)")) {
            guard let url = model.vault?.url else { return }
            openWindow(id: "entry", value: PopOutTarget(entryID: entryID, vault: url))
        }
    }
}

/// Una entrada en su propia ventana pequeña. Con la chincheta se queda encima de todo.
struct PopOutEntryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let target: PopOutTarget
    @State private var pinned = false
    @State private var window: NSWindow?

    var body: some View {
        let vault = model.openVault(target.vault)
        let entry = vault?.locate(target.entryID)?.entry
        VStack(alignment: .leading, spacing: 14) {
            if let vault, let entry {
                HStack(spacing: 10) {
                    EntryIcon(entry: entry, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.title.isEmpty ? L("Sin título") : entry.title).font(.ui(15, .semibold)).lineLimit(1)
                        Text(vault.name).font(.ui(11)).foregroundStyle(Theme.textTertiary)
                    }
                    Spacer()
                    IconButton(symbol: pinned ? "pin.fill" : "pin", help: pinned ? L("Dejar de fijar") : L("Fijar encima de todo"),
                               tint: pinned ? Theme.text : Theme.textSecondary) {
                        pinned.toggle()
                        window?.level = pinned ? .floating : .normal
                    }
                }
                switch entry.kind {
                case .card:
                    CardDetail(entry: entry)
                case .identity:
                    ScrollView { IdentityDetail(entry: entry) }.frame(maxHeight: 460)
                case .note:
                    ScrollView { MarkdownNotes(text: entry.notes) }.padding(14).card()
                case .login:
                    VStack(spacing: 0) {
                        FieldRow(label: L("Usuario"), value: vault.resolve(entry.userName), copyLabel: L("Usuario"))
                        PasswordRow(password: vault.resolve(entry.string(FieldKey.password)), showStrength: false)
                        if !entry.url.isEmpty { URLRow(url: vault.resolve(entry.url)) }
                        if let totp = TOTP.from(entry) { TOTPRow(totp: totp) }
                    }
                    .card()
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "lock").font(.system(size: 20)).foregroundStyle(Theme.textTertiary)
                    Text("La base está bloqueada").font(.ui(13, .medium))
                    Button("Cerrar") { dismiss() }.buttonStyle(GButtonStyle(kind: .secondary, compact: true))
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            }
        }
        .padding(16)
        .frame(width: 360)
        .background(Theme.background)
        .background(WindowReader { window = $0 })
    }
}

// MARK: - Historial

struct HistorySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Int?
    @State private var reveal = false
    @State private var confirmDelete = false

    var body: some View {
        let entry = model.selectedEntry?.entry
        let history = entry?.history ?? []
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Historial").font(.ui(18, .semibold))
                    Text(entry?.title ?? "").font(.ui(12)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                IconButton(symbol: "xmark", help: "Cerrar", size: 28) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(20)

            if let entry, !history.isEmpty {
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(history.indices.reversed(), id: \.self) { index in
                                let newer = index + 1 < history.count ? history[index + 1] : entry
                                Button { selected = index } label: {
                                    VersionRow(version: history[index], changes: history[index].changes(to: newer), selected: selected == index)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected == index ? .isSelected : [])
                            }
                        }
                        .padding(10)
                    }
                    .frame(width: 250)
                    .background(Theme.backgroundSubtle)

                    Divider()

                    if let index = selected, history.indices.contains(index) {
                        VersionDetail(entry: entry, index: index, reveal: $reveal) {
                            model.restoreHistory(index, of: entry.uuid)
                            selected = nil
                        } onDelete: {
                            confirmDelete = true
                        }
                        .confirmationDialog("¿Borrar esta versión del historial?", isPresented: $confirmDelete) {
                            Button("Borrar versión", role: .destructive) {
                                model.deleteHistory(index, of: entry.uuid)
                                selected = nil
                            }
                        }
                    } else {
                        Text("Elige una versión para ver qué cambió")
                            .font(.ui(13)).foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .hairline(.top)
            } else {
                Text("Esta entrada no tiene versiones anteriores.")
                    .font(.ui(13)).foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 760, height: 520)
        .background(Theme.background)
        .onAppear { selected = history.indices.last }
    }
}

private struct VersionRow: View {
    let version: KDBX.Entry
    let changes: [FieldChange]
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(version.modified.map { $0.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(appLocale)) } ?? L("Sin fecha"))
                .font(.ui(13, .medium))
            Text(changes.isEmpty ? L("Sin cambios en los campos") : L("Después cambió: ") + changes.map(\.label).joined(separator: ", "))
                .font(.ui(11))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? Theme.selected : .clear))
        .contentShape(Rectangle())
    }
}

/// Lo que tenía la versión elegida frente a la actual, con botón para volver a ella.
private struct VersionDetail: View {
    let entry: KDBX.Entry
    let index: Int
    @Binding var reveal: Bool
    let onRestore: () -> Void
    let onDelete: () -> Void

    var body: some View {
        let version = entry.history[index]
        let changes = version.changes(to: entry)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Diferencias con la versión actual").font(.ui(13, .semibold))
                Spacer()
                if changes.contains(where: \.secret) {
                    Toggle("Mostrar contraseñas", isOn: $reveal).toggleStyle(.switch).controlSize(.mini).font(.ui(12))
                }
            }
            ScrollView {
                VStack(spacing: 10) {
                    if changes.isEmpty {
                        Text("Es igual que la actual.").font(.ui(13)).foregroundStyle(Theme.textSecondary)
                    }
                    ForEach(changes) { change in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(change.label).font(.ui(11, .medium)).foregroundStyle(Theme.textTertiary)
                            diffLine(L("Antes"), change.old, secret: change.secret, tint: Theme.red)
                            diffLine(L("Ahora"), change.new, secret: change.secret, tint: Theme.green)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card()
                    }
                }
            }
            HStack {
                Button("Borrar versión", role: .destructive, action: onDelete)
                    .buttonStyle(GButtonStyle(kind: .ghost, compact: true))
                    .foregroundStyle(Theme.red)
                Spacer()
                Button("Restaurar esta versión", action: onRestore)
                    .buttonStyle(GButtonStyle(kind: .primary))
                    .disabled(changes.isEmpty)
            }
        }
        .padding(18)
    }

    private func diffLine(_ label: String, _ value: String, secret: Bool, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.ui(11, .medium)).foregroundStyle(tint).frame(width: 40, alignment: .leading)
            Group {
                if value.isEmpty {
                    Text("vacío").foregroundStyle(Theme.textTertiary)
                } else if secret && !reveal {
                    Text(String(repeating: "•", count: min(max(value.count, 8), 20)))
                } else {
                    Text(value)
                }
            }
            .font(secret ? .mono(12) : .ui(12))
            .textSelection(.enabled)
            .lineLimit(4)
        }
    }
}

private extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}
