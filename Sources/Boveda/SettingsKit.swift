import AppKit
import BovedaCore
import SwiftUI

// MARK: - Ventana de Ajustes (⌘,)

/// Apartados de Ajustes, en el orden de la barra lateral.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, security, audit, backups, browsers, agents

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L("General")
        case .appearance: return L("Apariencia")
        case .security: return L("Seguridad")
        case .audit: return L("Auditoría")
        case .backups: return L("Copias")
        case .browsers: return L("Navegadores")
        case .agents: return L("Agentes")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "paintpalette"
        case .security: return "lock"
        case .audit: return "checkmark.shield"
        case .backups: return "clock.arrow.circlepath"
        case .browsers: return "globe"
        case .agents: return "sparkles"
        }
    }

    /// Grupo de la barra lateral; nil va arriba, sin título.
    var group: String? {
        switch self {
        case .general, .appearance, .security: return nil
        case .audit, .backups: return L("Contraseñas")
        case .browsers, .agents: return L("Conexiones")
        }
    }

    /// Lo que se puede buscar dentro del apartado: los títulos de sus ajustes.
    var keywords: [String] {
        switch self {
        case .general: return [L("Abrir la última base de datos al iniciar"), L("Abrir Hush al iniciar sesión en el Mac"), L("Búsqueda rápida"), L("Logos"), L("Atajos de teclado"), L("Actualizaciones"), L("Bases de datos")]
        case .appearance: return [L("Tema"), L("Icono en la barra de menús"), L("Ocultar el icono del Dock"), L("Mantener la ventana encima de todo")]
        case .security: return [L("Bloqueo"), L("Portapapeles"), L("Touch ID"), L("Contraseña maestra")]
        case .audit: return [L("Filtraciones"), L("2FA"), L("SimpleLogin"), L("Alias de email")]
        case .backups: return [L("Copias de seguridad"), L("Finder")]
        case .browsers: return [L("Extensión"), L("Claves de acceso"), L("Guardar contraseñas"), L("Navegadores conectados")]
        case .agents: return [L("Dejar que los agentes usen tus contraseñas"), L("Claude Code"), L("Codex"), L("Gemini"), L("MCP"), L("Touch ID"), L("Ocultar a los agentes")]
        }
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return ([title] + keywords).contains { $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

struct SettingsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("settingsPane") private var pane: SettingsPane = .general
    @State private var query = ""

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(pane: $pane, query: $query)
                .frame(width: 216)
            Group {
                switch pane {
                case .general: GeneralSettings()
                case .appearance: AppearanceSettings()
                case .security: SecuritySettings()
                case .audit: AuditSettings()
                case .backups: BackupSettings()
                case .browsers: BrowserSettings()
                case .agents: AgentSettings()
                }
            }
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: pane)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()  // La barra lateral sube bajo los semáforos, sin franja de título.
        .frame(width: 800, height: 580)
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .navigationTitle(pane.title)
    }
}

/// Barra lateral: título, buscador y los apartados agrupados, con iconos de línea en gris.
private struct SettingsSidebar: View {
    @Binding var pane: SettingsPane
    @Binding var query: String
    @FocusState private var searching: Bool

    private var results: [SettingsPane] { SettingsPane.allCases.filter { $0.matches(query) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Ajustes")
                .font(.ui(18, .semibold))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 8)
                .padding(.bottom, 12)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.ui(12, .medium))
                    .foregroundStyle(Theme.textTertiary)
                TextField("Buscar ajustes…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.ui(13))
                    .focused($searching)
                    .onSubmit { if let first = results.first { pane = first } }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.fill))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(searching ? Theme.borderStrong : .clear))
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if query.isEmpty {
                        ForEach(groups, id: \.title) { group in
                            if let title = group.title {
                                Text(title)
                                    .font(.ui(12, .medium))
                                    .foregroundStyle(Theme.textTertiary)
                                    .padding(.horizontal, 8)
                                    .padding(.top, 14)
                                    .padding(.bottom, 4)
                            }
                            ForEach(group.panes) { row($0) }
                        }
                    } else if results.isEmpty {
                        Text("Sin resultados")
                            .font(.ui(13))
                            .foregroundStyle(Theme.textTertiary)
                            .padding(.horizontal, 8)
                    } else {
                        ForEach(results) { row($0) }
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 10)
        .padding(.top, 46)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.backgroundSubtle)
        .hairline(.trailing)
    }

    private var groups: [(title: String?, panes: [SettingsPane])] {
        var out: [(title: String?, panes: [SettingsPane])] = []
        for pane in SettingsPane.allCases {
            if let last = out.indices.last, out[last].title == pane.group {
                out[last].panes.append(pane)
            } else {
                out.append((pane.group, [pane]))
            }
        }
        return out
    }

    private func row(_ item: SettingsPane) -> some View {
        SidebarRow(item: item, selected: item == pane) { pane = item }
    }

    private struct SidebarRow: View {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        let item: SettingsPane
        let selected: Bool
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 9) {
                    Image(systemName: item.symbol)
                        .font(.ui(13))
                        .foregroundStyle(selected ? Theme.text : Theme.textSecondary)
                        .frame(width: 18)
                    Text(item.title)
                        .font(.ui(13, selected ? .medium : .regular))
                        .foregroundStyle(selected ? Theme.text : Theme.textSecondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Theme.selected : hovering ? Theme.hover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: selected)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

// MARK: - Piezas de cada apartado

/// Página de un apartado: título grande y sus secciones, con scroll.
struct SettingsPage<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text(title)
                    .font(.ui(22, .semibold))
                    .foregroundStyle(Theme.text)
                content
            }
            // Ancho fijo: así las tarjetas miden lo mismo haya o no barra de desplazamiento.
            .frame(width: 500, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 36)
            .padding(.top, 40)
            .padding(.bottom, 36)
        }
        .scrollIndicators(.automatic)
    }
}

/// Sección: título encima, una tarjeta con las filas separadas por una línea fina y, si hace falta, una nota debajo.
struct SettingsSection<Content: View, Footer: View>: View {
    var title: LocalizedStringKey?
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    init(_ title: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.title = title
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.ui(13, .semibold))
                    .foregroundStyle(Theme.text)
            }
            SettingsCard { content }
            footer
                .font(.ui(11.5))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }
}

extension SettingsSection where Footer == EmptyView {
    init(_ title: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
        self.footer = EmptyView()
    }
}

extension SettingsSection where Footer == Text {
    init(_ title: LocalizedStringKey? = nil, footer: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
        self.footer = Text(footer)
    }
}

/// Tarjeta con borde fino; cada vista de dentro es una fila y entre filas va una línea.
struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Group(subviews: content) { rows in
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    row
                    if row.id != rows.last?.id {
                        Rectangle().fill(Theme.border).frame(height: 1).padding(.horizontal, 14)
                    }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.background))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border))
    }
}

/// Fila: título, explicación corta debajo y el control a la derecha.
struct SettingsRow<Leading: View, Trailing: View>: View {
    var title: Text
    var detail: Text?
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 3) {
                title
                    .font(.ui(13))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    detail
                        .font(.ui(11.5))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 16)
            trailing
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
    }
}

extension SettingsRow where Leading == EmptyView {
    init(_ title: LocalizedStringKey, detail: LocalizedStringKey? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = Text(title)
        self.detail = detail.map { Text($0) }
        self.leading = EmptyView()
        self.trailing = trailing()
    }

    /// Para textos que no se traducen (nombres de archivo, de webs…) o que ya vienen traducidos.
    init(verbatim title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = Text(verbatim: title)
        self.detail = detail.map { Text(verbatim: $0) }
        self.leading = EmptyView()
        self.trailing = trailing()
    }
}

extension SettingsRow where Leading == EmptyView, Trailing == EmptyView {
    /// Fila de solo texto.
    init(_ title: LocalizedStringKey, detail: LocalizedStringKey? = nil) {
        self.init(title, detail: detail) { EmptyView() }
    }
}

/// Fila con interruptor.
struct SettingsToggle: View {
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    @Binding var isOn: Bool

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
    }

    var body: some View {
        SettingsRow(title, detail: detail) {
            Toggle(title, isOn: $isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
    }
}

/// Menú desplegable para la derecha de una fila: caja con borde fino, el valor a la izquierda y ⌃⌄ gris a la derecha.
/// Sustituye al menú nativo, que en macOS pinta un botón de color que desentona con las tarjetas.
struct SettingsMenu<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, label: String)]
    var width: CGFloat = 150
    @State private var hovering = false

    var body: some View {
        Menu {
            ForEach(options, id: \.value) { option in
                Toggle(isOn: Binding(get: { selection == option.value }, set: { if $0 { selection = option.value } })) {
                    Text(verbatim: option.label)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(verbatim: options.first { $0.value == selection }?.label ?? "")
                    .font(.ui(13))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.ui(10, .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .frame(width: width, height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Theme.hover : Theme.background))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.border))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .accessibilityLabel(Text(verbatim: title))
    }
}
