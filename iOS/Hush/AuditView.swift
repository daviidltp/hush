import BovedaCore
import KDBXKit
import SwiftUI

/// Auditoría: resumen en tarjetas; cada una abre la lista de entradas de ese apartado.
struct AuditScreen: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model

    enum Category: String, CaseIterable, Identifiable {
        case all, pwned, reused, similar, weak, expired
        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "Todas"
            case .pwned: return "Filtradas"
            case .reused: return "Repetidas"
            case .similar: return "Parecidas"
            case .weak: return "Débiles"
            case .expired: return "Caducadas"
            }
        }

        /// Símbolo relleno, en blanco sobre el círculo de color.
        var symbol: String {
            switch self {
            case .all: return "exclamationmark.shield.fill"
            case .pwned: return "exclamationmark.triangle.fill"
            case .reused: return "square.on.square.fill"
            case .similar: return "equal"
            case .weak: return "lock.open.fill"
            case .expired: return "clock.fill"
            }
        }

        var tint: Color {
            switch self {
            case .all: return Theme.iconRed
            case .pwned: return Theme.iconOrange
            case .reused: return Theme.iconPink
            case .similar: return Theme.iconPurple
            case .weak: return Theme.iconRed
            case .expired: return Theme.iconBlue
            }
        }

        var subtitle: String {
            switch self {
            case .all: return "Todas las que tienen algún problema"
            case .pwned: return "Aparecen en filtraciones conocidas"
            case .reused: return "La misma en varias cuentas"
            case .similar: return "Casi iguales a otra tuya"
            case .weak: return "Fáciles de adivinar"
            case .expired: return "Ya pasó su fecha de caducidad"
            }
        }

        func ids(_ audit: Audit) -> Set<UUID> {
            switch self {
            case .all: return audit.all.subtracting(audit.missing2FA).union(audit.pwned.keys)
            case .pwned: return Set(audit.pwned.keys)
            case .reused: return Set(audit.duplicates.keys)
            case .similar: return Set(audit.similar.keys)
            case .weak: return audit.allWeak
            case .expired: return audit.expired
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let audit = model.audit {
                    Text("Cambia las contraseñas con problemas para proteger tus cuentas.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .padding(.bottom, 4)
                    ForEach([Category.pwned, .weak, .reused, .similar, .expired]) { card($0, audit: audit) }
                    allRow(audit).padding(.top, 8)
                    breachesRow
                } else {
                    ProgressView("Revisando contraseñas…")
                        .frame(maxWidth: .infinity, minHeight: 300)
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 4)
            .padding(.bottom, 120)
        }
        .background(HushBackground())
        .navigationTitle("Auditoría")
        .navigationDestination(for: Category.self) { AuditListScreen(category: $0) }
        .navigationDestination(for: UUID.self) { EntryDetailView(id: $0) }
    }

    /// Tarjeta de un apartado: círculo de color con el icono, título, explicación y el número grande.
    /// Todas iguales; tocarla abre la lista.
    @ScaledMetric(relativeTo: .footnote) private var subtitleHeight: CGFloat = 34

    private func card(_ category: Category, audit: Audit) -> some View {
        let count = category.ids(audit).count
        let subtitle = category == .pwned ? pwnedSubtitle : category.subtitle
        return NavigationLink(value: category) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    CategoryBadge(category: category, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(category.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.text)
                        // Siempre reserva dos líneas, para que todas las tarjetas midan lo mismo.
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: subtitleHeight, alignment: .topLeading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.textTertiary)
                        .padding(.top, 2)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(count)")
                        .font(.title.weight(.bold).monospacedDigit())
                        .foregroundStyle(Theme.text)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: count)
                    Text(count == 1 ? "contraseña" : "contraseñas")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radiusLarge, style: .continuous).fill(Theme.backgroundSubtle))
            .surfaceOutline()
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusLarge, style: .continuous))
        }
        .buttonStyle(TilePressStyle())
        .accessibilityLabel("\(category.title), \(subtitle): \(count)")
    }

    private func allRow(_ audit: Audit) -> some View {
        NavigationLink(value: Category.all) {
            HStack(spacing: 12) {
                CategoryBadge(category: .all, size: 32)
                Text("Ver todas con problemas").font(.body.weight(.medium)).foregroundStyle(Theme.text)
                Spacer()
                Text("\(Category.all.ids(audit).count)").monospacedDigit().foregroundStyle(Theme.textTertiary)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: Theme.radiusLarge, style: .continuous).fill(Theme.backgroundSubtle))
            .surfaceOutline()
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusLarge, style: .continuous))
        }
        .buttonStyle(TilePressStyle())
    }

    private var pwnedSubtitle: String {
        if !model.checkBreaches { return "Activa la búsqueda en filtraciones para comprobarlas" }
        return model.pwnedChecking ? "Comprobando…" : Category.pwned.subtitle
    }

    @ViewBuilder private var breachesRow: some View {
        @Bindable var model = model
        Card {
            Toggle(isOn: $model.checkBreaches) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Theme.iconGreen))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Buscar en filtraciones").font(.body.weight(.medium))
                        Text("Nunca se envía la contraseña.")
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .tint(Theme.green)
            .padding(16)
        }
    }
}

/// Entradas de una categoría de la auditoría.
struct AuditListScreen: View {
    @Environment(AppModel.self) private var model
    let category: AuditScreen.Category

    var body: some View {
        let audit = model.audit
        let ids = audit.map { category.ids($0) } ?? []
        let entries = (model.vault?.root.allEntries(excluding: model.excluded) ?? [])
            .filter { ids.contains($0.uuid) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        List {
            ForEach(entries, id: \.uuid) { entry in
                NavigationLink(value: entry.uuid) {
                    HStack(alignment: .top, spacing: 12) {
                        EntryAvatar(title: entry.title, icon: model.icon(for: entry))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.title.isEmpty ? "Sin título" : entry.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(Theme.text)
                            ForEach(audit?.issues(for: entry.uuid).filter { !$0.contains("2FA") } ?? [], id: \.self) { issue in
                                Text(issue)
                                    .font(.footnote)
                                    .foregroundStyle(audit?.pwned[entry.uuid] != nil && issue.contains("filtraciones") ? Theme.red : Theme.textSecondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(Theme.backgroundSubtle)
                .listRowSeparator(.hidden)
            }
            if entries.isEmpty {
                ContentUnavailableView("Todo en orden", systemImage: "checkmark.seal",
                                       description: Text("No hay contraseñas en este apartado."))
                    .listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .background(HushBackground())
        .navigationTitle(category == .all ? "Con problemas" : category.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Círculo de color con el icono blanco de un apartado de la auditoría.
struct CategoryBadge: View {
    let category: AuditScreen.Category
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: category.symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(category.tint))
            .accessibilityHidden(true)
    }
}

/// Al pulsar una tarjeta se hunde un poco.
struct TilePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 1), value: configuration.isPressed)
    }
}
