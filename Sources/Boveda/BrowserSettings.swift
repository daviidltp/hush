import AppKit
import BovedaCore
import SwiftUI

/// Ajustes → Navegadores: cómo instalar la extensión y qué navegadores están conectados.
struct BrowserSettings: View {
    @State private var paired = BrowserBridge.paired
    @State private var passkeys = Preferences.passkeysEnabled
    @State private var offerToSave = Preferences.offerToSaveLogins
    @State private var neverSites = Preferences.neverSaveSites

    var body: some View {
        SettingsPage(title: L("Navegadores")) {
            SettingsSection("Instalar la extensión", footer: "En las webs, al pulsar en el campo de usuario o contraseña salen tus cuentas de esa web. ⇧⌘L rellena con la última que usaste. Si la cuenta tiene 2FA, el código queda copiado.") {
                step(1, L("Abre la carpeta de la extensión.")) {
                    Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([BrowserBridge.extensionFolder.appending(path: "chromium")]) }
                        .buttonStyle(GButtonStyle(compact: true))
                }
                step(2, L("Chrome, Brave, Edge, Arc o Helium: ve a «extensiones», activa el «modo de desarrollador» y pulsa «Cargar descomprimida». Elige la carpeta «chromium».")) {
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
                SettingsToggle("Ofrecer guardar contraseñas nuevas",
                               detail: "Cuando entres o te registres en una web con una cuenta que Hush no tiene, la extensión te ofrecerá guardarla; si ya la tienes con otra contraseña, actualizarla. Apagado, la extensión no mira lo que escribes.",
                               isOn: $offerToSave)
            }
            .onChange(of: passkeys) { Preferences.passkeysEnabled = passkeys }
            .onChange(of: offerToSave) { Preferences.offerToSaveLogins = offerToSave }

            SettingsSection("No preguntar en estas webs", footer: "Webs en las que pulsaste «No preguntar en esta web». Si quitas una, Hush volverá a ofrecer guardar ahí.") {
                if neverSites.isEmpty {
                    SettingsRow("Ninguna todavía.")
                }
                ForEach(neverSites, id: \.self) { site in
                    SettingsRow(verbatim: site) {
                        Button("Quitar") {
                            Preferences.neverSaveSites.removeAll { $0 == site }
                            neverSites = Preferences.neverSaveSites
                        }
                        .buttonStyle(GButtonStyle(compact: true))
                        .help(L("Volver a ofrecer guardar en \(site)"))
                    }
                }
            }
            .disabled(!offerToSave)

            SettingsSection("Navegadores conectados") {
                if paired.isEmpty {
                    SettingsRow("Ninguno todavía.")
                }
                ForEach(paired.keys.sorted(), id: \.self) { client in
                    SettingsRow(verbatim: paired[client] ?? L("Navegador"), detail: L("Código \(BrowserBridge.code(for: client))")) {
                        Button("Desconectar") {
                            BrowserBridge.paired[client] = nil
                            paired = BrowserBridge.paired
                        }
                        .buttonStyle(GButtonStyle(compact: true))
                    }
                }
            }
        }
        .onAppear {
            paired = BrowserBridge.paired
            neverSites = Preferences.neverSaveSites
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
