import AppKit
import BovedaCore
import SwiftUI

/// Ajustes → Agentes: encender el acceso, cómo conectar Claude Code, Codex u otros, quién tiene permiso y qué ha leído.
/// Al encenderlo se abre `AgentOnboarding`, que explica cómo funciona.
struct AgentSettings: View {
    @State private var enabled = Preferences.agentsEnabled
    @State private var approved = AgentBridge.approved
    @State private var log = AgentBridge.log
    @State private var agent: AgentKind = .claude
    @State private var onboarding = false

    var body: some View {
        SettingsPage(title: L("Agentes")) {
            SettingsSection {
                SettingsToggle("Dejar que los agentes usen tus contraseñas",
                               detail: "Buscan tus cuentas y las usan sin verlas mientras Hush esté desbloqueada. Cada uso pide Touch ID.",
                               isOn: $enabled)
                SettingsRow("Cómo funciona", detail: "Web, Terminal, Touch ID y lo privado, en cuatro tarjetas.") {
                    Button("Ver") { onboarding = true }
                        .buttonStyle(GButtonStyle(compact: true))
                }
            }

            SettingsSection("Conectar un agente") {
                AgentConnectPicker(kind: $agent, path: AgentBridge.agentURL.path)
                    .padding(14)
            }
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.5)

            SettingsSection("Lo privado", footer: "Conviene ocultar el banco, el correo con el que recuperas tus cuentas, tu Apple ID, Hacienda y Seguridad Social, las carteras de criptomonedas y los códigos de recuperación.") {
                SettingsRow("Ocultar a los agentes", detail: "Haz clic derecho en la entrada o en el grupo y elige «Ocultar a los agentes». Un grupo oculto esconde todo lo que tiene dentro. Las tarjetas y la papelera nunca se dan.") {
                    Image(systemName: "eye.slash")
                        .font(.ui(14))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            SettingsSection("Agentes con permiso") {
                if approved.isEmpty {
                    SettingsRow("Ninguno todavía.")
                }
                ForEach(approved.keys.sorted(), id: \.self) { key in
                    SettingsRow(verbatim: AgentBridge.displayName(key: key, path: approved[key] ?? key)) {
                        Button("Quitar permiso") { AgentBridge.approved[key] = nil }
                            .buttonStyle(GButtonStyle(compact: true))
                    }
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
