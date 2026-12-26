import LocalAuthentication
import AppKit
import BovedaCore
import SwiftUI

/// Ajustes → Agentes: encender el acceso, cómo conectar Claude Code, Codex u otros, quién tiene permiso y qué ha leído.
/// Al encenderlo se abre `AgentOnboarding`, que explica cómo funciona.
struct AgentSettings: View {
    @State private var enabled = Preferences.agentsEnabled
    @State private var approved = AgentBridge.approved
    @State private var log = AgentBridge.log
    @State private var onboarding = false

    var body: some View {
        SettingsPage(title: L("Agentes")) {
            SettingsSection {
                SettingsToggle("Dejar que los agentes usen tus contraseñas",
                               detail: "Solo mientras Hush esté desbloqueada. Guardar, modificar y borrar siempre requiere tu permiso.",
                               isOn: $enabled)
                SettingsRow("Cómo funciona", detail: "Cómo se usan tus cuentas en la web y en Terminal.") {
                    Button("Ver") { onboarding = true }
                        .buttonStyle(GButtonStyle(compact: true))
                }
            }

            if !approved.isEmpty {
                SettingsSection("Uso automático", footer: "Actívalo solo para agentes de confianza. Podrán usar contraseñas y campos protegidos de todas las bases abiertas sin preguntar. En la ficha de cada cuenta puedes exigir Touch ID u ocultarla.") {
                    ForEach(approved.keys.sorted(), id: \.self) { key in
                        AgentPermissionRow(key: key, name: AgentBridge.displayName(key: key, path: approved[key] ?? key), enabled: enabled)
                    }
                }
            }

            SettingsSection("Conectar un agente") {
                AgentConnectPrompt(path: AgentBridge.agentURL.path)
                    .padding(14)
            }
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.5)

            SettingsSection("Lo privado", footer: "Conviene ocultar el banco, el correo con el que recuperas tus cuentas, tu Apple ID, Hacienda y Seguridad Social, las carteras de criptomonedas y los códigos de recuperación.") {
                SettingsRow("Ocultar a los agentes", detail: "Haz clic derecho en la entrada o en el grupo y elige «Ocultar a los agentes». Un grupo oculto esconde todo lo que tiene dentro. La papelera nunca se da.") {
                    Image(systemName: "eye.slash")
                        .font(.ui(14))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            SettingsSection("Tarjetas") {
                SettingsRow("Rellenar en formularios de pago", detail: "Un agente ve el nombre, la marca y las cuatro últimas cifras, nunca el número, el CVV ni el PIN. Cada vez que quiera usar una, Touch ID te enseña la web y la tarjeta. Hush nunca pulsa «Pagar». Una vez escrita, la web puede leerla, y también un agente que controle ese navegador: aprueba solo compras que hayas pedido.") {
                    Image(systemName: "creditcard")
                        .font(.ui(14))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            SettingsSection("Últimas lecturas", footer: "Solo se apunta qué entrada se ha leído y quién, nunca la contraseña.") {
                if log.isEmpty {
                    SettingsRow("Ningún agente ha leído nada todavía.")
                }
                ForEach(log.prefix(30)) { item in
                    SettingsRow(verbatim: item.title.isEmpty ? L("Sin título") : item.title, detail: "\(item.agent) · \(item.vault)") {
                        Text(item.date, format: .relative(presentation: .named))
                            .font(.ui(11.5))
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                if !log.isEmpty {
                    SettingsRow("Borrar el registro") {
                        Button("Borrar") { AgentBridge.clearLog() }
                            .buttonStyle(GButtonStyle(compact: true))
                    }
                }
            }
        }
        .onChange(of: enabled) {
            Preferences.agentsEnabled = enabled
            if enabled { onboarding = true }
        }
        .sheet(isPresented: $onboarding) { AgentOnboarding() }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: AgentBridge.changed)) { _ in refresh() }
    }

    private func refresh() {
        approved = AgentBridge.approved
        log = AgentBridge.log
    }
}


private struct AgentPermissionRow: View {
    let key: String
    let name: String
    let enabled: Bool
    @State private var automatic = false
    @State private var pending = false
    @State private var failed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: automatic ? "checkmark.shield.fill" : "touchid")
                .font(.ui(18, .medium))
                .foregroundStyle(automatic ? Theme.green : Theme.textSecondary)
                .frame(width: 34, height: 34)
                .background(Theme.background, in: RoundedRectangle(cornerRadius: Theme.radius))
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name).font(.ui(13, .semibold)).lineLimit(1).truncationMode(.middle)
                Text(automatic ? "Solo pregunta en cuentas marcadas o con referencias" : "Touch ID cada 10 minutos por cuenta y campo")
                    .font(.ui(11.5)).foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 8)
            if pending { ProgressView().controlSize(.small) }
            Toggle("Uso automático", isOn: Binding(get: { automatic }, set: change))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .disabled(pending || (!enabled && !automatic))
                .accessibilityLabel("Uso automático de \(name)")
            Menu {
                Button("Quitar permiso", role: .destructive) { AgentBridge.approved[key] = nil }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(pending)
            .accessibilityLabel("Opciones de \(name)")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .onAppear { automatic = AgentPermission.automatic(key) }
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: automatic)
        .alert("No se pudo guardar el permiso", isPresented: $failed) { Button("Aceptar") {} }
    }

    private func change(_ value: Bool) {
        guard value else { AgentPermission.revoke(key); automatic = false; return }
        pending = true
        Task {
            defer { pending = false }
            do { try await AgentPermission.allow(key, name: name) }
            catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) { return }
            catch { failed = true }
            automatic = AgentPermission.automatic(key)
        }
    }
}
