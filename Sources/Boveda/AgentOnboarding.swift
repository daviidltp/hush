import AppKit
import BovedaCore
import SwiftUI

// MARK: - Agentes que se pueden conectar

/// Agentes con su orden para conectar `hush-agent` como servidor MCP.
enum AgentKind: String, CaseIterable, Identifiable {
    case claude, codex, gemini, other

    var id: String { rawValue }

    var name: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .gemini: return "Gemini CLI"
        case .other: return L("Otros")
        }
    }

    /// Lo que se copia: una orden para la Terminal o, para otros agentes, la configuración MCP en JSON.
    func command(_ path: String) -> String {
        switch self {
        case .claude: return "claude mcp add --scope user hush -- \"\(path)\""
        case .codex: return "codex mcp add hush -- \"\(path)\""
        case .gemini: return "gemini mcp add --scope user hush \"\(path)\""
        case .other: return "{\n  \"mcpServers\": {\n    \"hush\": { \"command\": \"\(path)\" }\n  }\n}"
        }
    }

    var hint: String {
        switch self {
        case .other: return L("Cursor, Windsurf y cualquier agente con MCP: añade esto a su configuración.")
        default: return L("Pégala en la Terminal y reinicia el agente.")
        }
    }
}

/// Logo del agente en un recuadro redondeado con su color.
struct AgentLogo: View {
    let kind: AgentKind
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(tile)
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(Theme.border.opacity(kind == .gemini || kind == .other ? 1 : 0))
            glyph.frame(width: size * 0.56, height: size * 0.56)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var tile: Color {
        switch kind {
        case .claude: return Color(nsColor: NSColor(hex: 0xD97757))
        case .codex: return Color(nsColor: NSColor(hex: 0x0D0D0D))
        case .gemini: return Color.white
        case .other: return Theme.fill
        }
    }

    @ViewBuilder private var glyph: some View {
        switch kind {
        case .claude:
            Image("AgentClaude").renderingMode(.template).resizable().scaledToFit().foregroundStyle(.white)
        case .codex:
            Image("AgentOpenAI").renderingMode(.template).resizable().scaledToFit().foregroundStyle(.white)
        case .gemini:
            Image("AgentGemini").renderingMode(.template).resizable().scaledToFit()
                .foregroundStyle(LinearGradient(colors: [Color(nsColor: NSColor(hex: 0x4796E3)), Color(nsColor: NSColor(hex: 0x9177C7)), Color(nsColor: NSColor(hex: 0xCA6673))],
                                                startPoint: .bottomLeading, endPoint: .topTrailing))
        case .other:
            Image(systemName: "ellipsis").font(.system(size: size * 0.4, weight: .bold)).foregroundStyle(Theme.textSecondary)
        }
    }
}

/// La orden de un agente en monoespaciada, con el botón de copiar.
struct AgentCommandBox: View {
    let text: String
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(verbatim: text)
                .font(.mono(11.5))
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                withAnimation(.easeOut(duration: 0.15)) { copied = true }
                Task {
                    try? await Task.sleep(for: .seconds(1.6))
                    withAnimation(.easeOut(duration: 0.15)) { copied = false }
                }
            } label: {
                Label(copied ? L("Copiada") : L("Copiar"), systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(GButtonStyle(kind: copied ? .secondary : .primary, compact: true))
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(minHeight: 40)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.field))
    }
}

/// Selector de agente (logo + nombre) y su orden.
struct AgentConnectPicker: View {
    @Binding var kind: AgentKind
    let path: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(AgentKind.allCases) { item in
                    Button { kind = item } label: {
                        VStack(spacing: 8) {
                            AgentLogo(kind: item, size: 34)
                            Text(verbatim: item.name)
                                .font(.ui(12, .medium))
                                .foregroundStyle(item == kind ? Theme.text : Theme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(item == kind ? Theme.backgroundSubtle : Theme.background))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(item == kind ? Theme.text.opacity(0.85) : Theme.border, lineWidth: item == kind ? 1.5 : 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: item.name))
                    .accessibilityAddTraits(item == kind ? .isSelected : [])
                }
            }
            AgentCommandBox(text: kind.command(path))
                .id(kind)
            Text(verbatim: kind.hint)
                .font(.ui(11.5))
                .foregroundStyle(Theme.textTertiary)
        }
        .animation(.easeOut(duration: 0.15), value: kind)
    }
}

// MARK: - Onboarding

/// Lo que se ve al encender «Dejar que los agentes usen tus contraseñas»: cómo funciona y cómo conectar un agente.
struct AgentOnboarding: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = 0
    @State private var agent: AgentKind = .claude

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if page == 0 { howItWorks.transition(slide(edge: .leading)) }
                else {
                    // Tiene menos contenido que la primera: se centra para no dejar un hueco abajo.
                    connect.frame(maxHeight: .infinity).transition(slide(edge: .trailing))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            HStack {
                HStack(spacing: 6) {
                    ForEach(0..<2) { i in
                        Capsule().fill(i == page ? Theme.text : Theme.borderStrong)
                            .frame(width: i == page ? 18 : 6, height: 6)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(Text("Paso \(page + 1) de 2"))
                Spacer()
                if page == 0 {
                    Button("Ahora no") { dismiss() }
                        .buttonStyle(GButtonStyle(kind: .ghost))
                    Button("Siguiente") { go(1) }
                        .buttonStyle(GButtonStyle(kind: .primary))
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Atrás") { go(0) }
                        .buttonStyle(GButtonStyle(kind: .ghost))
                    Button("Listo") { dismiss() }
                        .buttonStyle(GButtonStyle(kind: .primary))
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 18)
            .hairline(.top)
        }
        .frame(width: 640, height: 600)
        .background(Theme.sheet)
    }

    private func go(_ target: Int) {
        if reduceMotion { page = target } else { withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) { page = target } }
    }

    private func slide(edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: edge).combined(with: .opacity), removal: .move(edge: edge).combined(with: .opacity))
    }

    // MARK: Página 1

    private var howItWorks: some View {
        VStack(spacing: 22) {
            header(title: "Tus agentes, con tus contraseñas", subtitle: "Buscan tus cuentas y usan las contraseñas por ti, sin llegar a verlas.")
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    card(tint: Theme.blue, tag: "hush_fill", title: "Entra en webs", text: "La extensión escribe la contraseña en la página.") { BrowserArt() }
                    card(tint: Theme.green, tag: "hush_secret", title: "Usa claves en la Terminal", text: "Hush se la pasa una sola vez a la orden que la necesita.") { TerminalArt() }
                }
                GridRow {
                    card(tint: Theme.red, tag: nil, title: "Touch ID en cada uso", text: "Vale 10 minutos para esa cuenta.") { TouchIDArt() }
                    card(tint: Theme.amber, tag: nil, title: "Lo privado, oculto", text: "Clic derecho → «Ocultar a los agentes».") { HideArt() }
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 30)
    }

    private func card<Art: View>(tint: Color, tag: String?, title: LocalizedStringKey, text: LocalizedStringKey, @ViewBuilder art: () -> Art) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                LinearGradient(colors: [tint.opacity(0.16), tint.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)
                art()
            }
            .frame(height: 118)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(6)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(title).font(.ui(13, .semibold)).foregroundStyle(Theme.text)
                    if let tag {
                        Text(verbatim: tag)
                            .font(.mono(10, .medium))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 6)
                            .frame(height: 18)
                            .background(Capsule().fill(Theme.fill))
                    }
                }
                Text(text)
                    .font(.ui(12))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.background))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border))
    }

    // MARK: Página 2

    private var connect: some View {
        VStack(spacing: 22) {
            header(title: "Conecta tu agente", subtitle: agent == .other ? "Copia la configuración y añádela a tu agente. Se hace una vez." : "Copia la orden y pégala en la Terminal. Se hace una vez.")
            AgentConnectPicker(kind: $agent, path: AgentBridge.agentURL.path)
            HStack(spacing: 10) {
                Image(systemName: "hand.raised.fill")
                    .font(.ui(13))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Theme.fill))
                Text("La primera vez que un agente pida algo, Hush te preguntará si le das permiso.")
                    .font(.ui(12))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border))
        }
        .padding(.horizontal, 28)
        .padding(.top, 30)
    }

    private func header(title: LocalizedStringKey, subtitle: LocalizedStringKey) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.ui(22, .semibold))
                .foregroundStyle(Theme.text)
            Text(subtitle)
                .font(.ui(13))
                .foregroundStyle(Theme.textSecondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Ilustraciones (dibujadas con los tokens, se adaptan a claro y oscuro)

/// Mini ventana con su barra y su contenido, base de las ilustraciones.
private struct MiniWindow<Content: View>: View {
    var width: CGFloat = 170
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                ForEach(0..<3) { _ in Circle().fill(Theme.borderStrong).frame(width: 5, height: 5) }
            }
            .padding(.horizontal, 8)
            .frame(height: 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hairline(.bottom)
            content.padding(10)
        }
        .frame(width: width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.background))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.border))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
    }
}

/// Un agente escribe en el campo de contraseña de una web.
private struct BrowserArt: View {
    var body: some View {
        MiniWindow {
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(Theme.fill).frame(width: 60, height: 5)
                field { Capsule().fill(Theme.borderStrong).frame(width: 70, height: 4) }
                field {
                    HStack(spacing: 3) {
                        ForEach(0..<8) { _ in Circle().fill(Theme.text).frame(width: 4, height: 4) }
                        Rectangle().fill(Theme.blue).frame(width: 1.5, height: 10)
                    }
                }
                Capsule().fill(Theme.text).frame(height: 14)
                    .overlay(Capsule().fill(Theme.background).frame(width: 30, height: 3))
            }
        }
        .overlay(alignment: .trailing) {
            AgentBadge(kind: .claude).offset(x: 16, y: -14)
        }
    }

    private func field<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c().padding(.horizontal, 7).frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.field))
    }
}

/// Una orden de la Terminal recibe la clave sin mostrarla.
private struct TerminalArt: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            line("$", "deploy --token", Color.white.opacity(0.85))
            HStack(spacing: 5) {
                Image(systemName: "key.fill").font(.system(size: 8, weight: .bold))
                Text(verbatim: "hush_secret").font(.mono(9, .medium))
                Text(verbatim: "••••••").font(.mono(9))
            }
            .foregroundStyle(Color(nsColor: NSColor(hex: 0x62C28A)))
            .padding(.horizontal, 6).frame(height: 16)
            .background(Capsule().fill(Color(nsColor: NSColor(hex: 0x62C28A)).opacity(0.16)))
            line("✓", L("Listo"), Color(nsColor: NSColor(hex: 0x62C28A)))
        }
        .padding(12)
        .frame(width: 170, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: NSColor(hex: 0x111111))))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .overlay(alignment: .topTrailing) {
            AgentBadge(kind: .codex).offset(x: 14, y: -10)
        }
    }

    private func line(_ prompt: String, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Text(verbatim: prompt).foregroundStyle(Color.white.opacity(0.45))
            Text(verbatim: text).foregroundStyle(color)
        }
        .font(.mono(9.5))
    }
}

/// Huella con el tiempo que vale el permiso.
private struct TouchIDArt: View {
    var body: some View {
        ZStack {
            Circle().fill(Theme.background).frame(width: 66, height: 66)
                .overlay(Circle().strokeBorder(Theme.border))
                .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
            Image(systemName: "touchid")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(Theme.red)
        }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 3) {
                Image(systemName: "timer").font(.system(size: 9, weight: .semibold))
                Text(verbatim: "10 min").font(.ui(10, .semibold))
            }
            .foregroundStyle(Theme.onPrimary)
            .padding(.horizontal, 7).frame(height: 20)
            .background(Capsule().fill(Theme.primary))
            .offset(x: 26, y: 4)
        }
    }
}

/// Menú de clic derecho con «Ocultar a los agentes» marcado.
private struct HideArt: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            item(Capsule().fill(Theme.borderStrong).frame(width: 54, height: 4), highlighted: false)
            item(Capsule().fill(Theme.borderStrong).frame(width: 40, height: 4), highlighted: false)
            item(
                HStack(spacing: 5) {
                    Image(systemName: "eye.slash.fill").font(.system(size: 9, weight: .semibold))
                    Text("Ocultar a los agentes").font(.ui(10, .medium)).lineLimit(1)
                }
                .foregroundStyle(Color.white),
                highlighted: true
            )
            item(Capsule().fill(Theme.borderStrong).frame(width: 48, height: 4), highlighted: false)
        }
        .padding(4)
        .frame(width: 168)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.background))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.border))
        .shadow(color: .black.opacity(0.1), radius: 10, y: 4)
    }

    private func item<C: View>(_ content: C, highlighted: Bool) -> some View {
        content
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 5).fill(highlighted ? Color(nsColor: NSColor(hex: 0x0A6CFF)) : .clear))
    }
}

/// Logo pequeño de un agente, flotando sobre una ilustración.
private struct AgentBadge: View {
    let kind: AgentKind
    var body: some View {
        AgentLogo(kind: kind, size: 26)
            .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
    }
}
