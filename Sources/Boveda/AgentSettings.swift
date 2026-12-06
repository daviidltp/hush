import AppKit
import BovedaCore
import SwiftUI

/// Ajustes → Agentes: encender el acceso, cómo conectar Claude Code o Codex, quién tiene permiso y qué ha leído.
struct AgentSettings: View {
    @State private var enabled = Preferences.agentsEnabled
    @State private var approved = AgentBridge.approved
    @State private var log = AgentBridge.log

    private var agentPath: String { AgentBridge.agentURL.path }

    var body: some View {
        Form {
            Section {
                Toggle("Dejar que los agentes usen tus contraseñas", isOn: $enabled)
                    .onChange(of: enabled) { Preferences.agentsEnabled = enabled }
            } footer: {
                Text("Claude Code, Codex y otros agentes podrán buscar tus cuentas y usar tus contraseñas mientras Hush esté desbloqueada, sin verlas: la extensión las escribe en la web, o Hush se las pasa una sola vez a la orden que las necesita. Cada vez que un agente vaya a usar una contraseña, Hush te pide Touch ID; vale 10 minutos para esa cuenta.")
                    .font(.ui(11)).foregroundStyle(Theme.textTertiary)
            }

            Section {
                command("Claude Code", "claude mcp add --scope user hush -- \"\(agentPath)\"")
                command("Codex", "codex mcp add hush -- \"\(agentPath)\"")
            } header: {
                Text("Conectar un agente")
            } footer: {
                Text("Copia la orden y pégala en la Terminal. Para otro agente, añade un servidor MCP que ejecute la ruta de arriba.")
                    .font(.ui(11)).foregroundStyle(Theme.textTertiary)
            }
            .disabled(!enabled)

            Section {
                Text("Para que un agente no vea algo, haz clic derecho en la entrada o en el grupo y elige «Ocultar a los agentes». Un grupo oculto esconde todo lo que tiene dentro. Las tarjetas y la papelera nunca se dan.")
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Lo privado")
            } footer: {
                Text("Conviene ocultar el banco, el correo con el que recuperas tus cuentas, tu Apple ID, Hacienda y Seguridad Social, las carteras de criptomonedas y los códigos de recuperación.")
                    .font(.ui(11)).foregroundStyle(Theme.textTertiary)
            }

            Section("Agentes con permiso") {
                if approved.isEmpty {
                    Text("Ninguno todavía.").foregroundStyle(Theme.textSecondary)
                }
                ForEach(approved.keys.sorted(), id: \.self) { key in
                    HStack {
                        Text(AgentBridge.displayName(key: key, path: approved[key] ?? key))
                        Spacer()
                        Button("Quitar permiso") { AgentBridge.approved[key] = nil }
                    }
                }
            }

            Section {
                if log.isEmpty {
                    Text("Ningún agente ha leído nada todavía.").foregroundStyle(Theme.textSecondary)
                }
                ForEach(log.prefix(30)) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title.isEmpty ? L("Sin título") : item.title)
                            Text(verbatim: "\(item.agent) · \(item.vault)").font(.ui(11)).foregroundStyle(Theme.textTertiary)
                        }
                        Spacer()
                        Text(item.date, format: .relative(presentation: .named)).font(.ui(11)).foregroundStyle(Theme.textTertiary)
                    }
                }
                if !log.isEmpty {
                    Button("Borrar el registro") { AgentBridge.clearLog() }
                }
            } header: {
                Text("Últimas lecturas")
            } footer: {
                Text("Solo se apunta qué entrada se ha leído y quién, nunca la contraseña.")
                    .font(.ui(11)).foregroundStyle(Theme.textTertiary)
            }
        }
        .formStyle(.grouped)
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: AgentBridge.changed)) { _ in refresh() }
    }

    private func refresh() {
        approved = AgentBridge.approved
        log = AgentBridge.log
    }

    private func command(_ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled).lineLimit(2).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button("Copiar") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
    }
}
