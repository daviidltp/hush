import AppKit
import BovedaCore
import SwiftUI

/// Ajustes → Navegadores: cómo instalar la extensión y qué navegadores están conectados.
struct BrowserSettings: View {
    @State private var paired = BrowserBridge.paired
    @State private var passkeys = Preferences.passkeysEnabled
    @State private var offerToSave = Preferences.offerToSaveLogins
    @State private var relatedSites = Preferences.relatedSites
    @State private var neverSites = Preferences.neverSaveSites
    @State private var disabledSites = Preferences.disabledSites

    var body: some View {
        SettingsPage(title: L("Navegadores")) {
            SettingsSection("Instalar la extensión", footer: "En las webs, al pulsar en el campo de usuario o contraseña salen tus cuentas de esa web. ⇧⌘L rellena con la última que usaste. Si la cuenta tiene 2FA, el código queda copiado.") {
                step(1, L("Abre la carpeta de la extensión.")) {
                    Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([BrowserBridge.extensionFolder.appending(path: "chromium")]) }
                        .buttonStyle(GButtonStyle(compact: true))
                }
                step(2, L("Chrome, Brave, Edge, Arc, Helium o Ardia: ve a «extensiones», activa el «modo de desarrollador» y pulsa «Cargar descomprimida». Elige la carpeta «chromium».")) {
                    EmptyView()
                }
                step(3, L("Firefox o Zen: en about:config pon xpinstall.signatures.required en false. Después arrastra «Hush.xpi» a la ventana del navegador.")) {
                    EmptyView()
                }
                step(4, L("Abre la extensión y pulsa «Conectar con Hush». Hush te pedirá permiso una vez por navegador.")) {
                    EmptyView()
                }
            }

            SettingsSection("En las webs") {
                SettingsToggle("Guardar y usar claves de acceso (passkeys) con Hush",
                               detail: "Apagado (lo normal), las claves de acceso las da tu Mac o el navegador y la extensión no se mete. Encendido, cuando una web te ofrezca crear una clave de acceso o entrar con ella, Hush lo hará con la clave guardada en tu base (te pedirá confirmación cada vez); se guardan en el formato de las apps KeePass, así que también sirven en el móvil. El cambio se nota al recargar la web.",
                               isOn: $passkeys)
                SettingsToggle("Sugerir cuentas en webs asociadas",
                               detail: "Algunas webs comparten cuenta: la de microsoft.com sirve en live.com, hotmail.com u outlook.com; la de amazon.es, en amazon.com. Encendido, Hush también sugiere y rellena ahí tus cuentas, solo en conexiones cifradas (https). La lista es la que publica Apple para los gestores de contraseñas, más unos pocos grupos grandes.",
                               isOn: $relatedSites)
                SettingsToggle("Ofrecer guardar contraseñas nuevas",
                               detail: "Cuando entres o te registres en una web con una cuenta que Hush no tiene, la extensión te ofrecerá guardarla; si ya la tienes con otra contraseña, actualizarla. Apagado, la extensión no mira lo que escribes.",
                               isOn: $offerToSave)
            }
            .onChange(of: passkeys) { Preferences.passkeysEnabled = passkeys }
            .onChange(of: relatedSites) { Preferences.relatedSites = relatedSites }
            .onChange(of: offerToSave) { Preferences.offerToSaveLogins = offerToSave }

            SettingsSection("No preguntar en estas webs", footer: "Aquí Hush no ofrece guardar ni actualizar contraseñas, pero sigue sugiriendo y rellenando tus cuentas. Una web por línea; se guarda al escribir. También se añaden con «Nunca en esta web» en el aviso de guardar. Si borras una, Hush volverá a preguntar ahí.") {
                SiteListEditor(sites: $neverSites) { Preferences.neverSaveSites = $0 }
                    .padding(.horizontal, 9).padding(.vertical, 8)
            }
            .disabled(!offerToSave)

            SettingsSection("Hush desactivado en estas webs", footer: "En estas webs la extensión no hace nada en la página: ni sugiere cuentas, ni rellena, ni ofrece guardar. Una web por línea; se guarda al escribir. Útil si ahí usas otro gestor de contraseñas. También puedes desactivarla desde la extensión, en la web abierta. El cambio se nota al recargar la web.") {
                SiteListEditor(sites: $disabledSites) { Preferences.disabledSites = $0 }
                    .padding(.horizontal, 9).padding(.vertical, 8)
            }

            SettingsSection("Navegadores conectados", footer: "Los navegadores que llevan 30 días sin usarse se desconectan solos. Para volver a conectar uno, abre la extensión y pulsa «Conectar con Hush».") {
                if paired.names.isEmpty {
                    SettingsRow("Ninguno todavía.")
                }
                ForEach(paired.names.keys.sorted(), id: \.self) { client in
                    SettingsRow(verbatim: paired.names[client] ?? L("Navegador"), detail: L("Código \(BrowserBridge.code(for: client))")) {
                        Button("Desconectar") {
                            BrowserBridge.paired.remove(client)
                            paired = BrowserBridge.paired
                        }
                        .buttonStyle(GButtonStyle(compact: true))
                    }
                }
            }
        }
        .onAppear {
            BrowserBridge.shared.installHostManifests()
            BrowserBridge.forgetUnused()
            paired = BrowserBridge.paired
            neverSites = Preferences.neverSaveSites
            disabledSites = Preferences.disabledSites
        }
        .onReceive(NotificationCenter.default.publisher(for: BrowserBridge.disabledSitesChanged)) { _ in
            disabledSites = Preferences.disabledSites
        }
        // La extensión puede añadir webs con la ventana de Ajustes abierta.
        .onReceive(NotificationCenter.default.publisher(for: BrowserBridge.neverSaveChanged)) { _ in
            neverSites = Preferences.neverSaveSites
        }
    }

    private func step<Accessory: View>(_ number: Int, _ text: String, @ViewBuilder accessory: () -> Accessory) -> some View {
        SettingsRow(title: Text(verbatim: text), detail: nil) {
            Text(verbatim: "\(number)")
                .font(.ui(12, .semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Theme.fill))
        } trailing: {
            accessory()
        }
    }
}

/// Lista de webs como texto: una por línea, guardada al escribir. Cada línea vale como dominio
/// («superwall.com»), con www o como dirección entera; se guarda su dominio registrable.
private struct SiteListEditor: View {
    @Binding var sites: [String]
    let save: ([String]) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: $text)
            .font(.ui(13))
            .scrollContentBackground(.hidden)
            .scrollIndicators(.never)
            .focused($focused)
            .frame(minHeight: 72)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(verbatim: "ejemplo.com")
                        .font(.ui(13)).foregroundStyle(Theme.textTertiary)
                        .padding(.leading, 5).allowsHitTesting(false)
                }
            }
            .onAppear { text = sites.joined(separator: "\n") }
            .onChange(of: text) {
                let parsed = Self.parse(text)
                guard parsed != sites else { return }
                sites = parsed
                save(parsed)
            }
            // Si la extensión añade una web con Ajustes abierto, se ve aquí (sin pisar lo que escribes).
            .onChange(of: sites) {
                if Self.parse(text) != sites, !focused { text = sites.joined(separator: "\n") }
            }
            // Al salir del campo, el texto queda ordenado y sin líneas que no son webs.
            .onChange(of: focused) {
                if !focused { text = sites.joined(separator: "\n") }
            }
    }

    static func parse(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces).lowercased()
            guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
            guard let site = SaveLogin.siteKey(for: trimmed.contains("://") ? trimmed : "https://\(trimmed)"),
                  site.contains("."), seen.insert(site).inserted else { return nil }
            return site
        }.sorted()
    }
}
