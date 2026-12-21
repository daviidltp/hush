import AppKit
import BovedaCore
import KDBXKit
import SwiftUI

/// Cabecera común de las hojas: título, subtítulo y botón de cerrar.
private struct SheetHeader: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var subtitle: String?

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.ui(18, .semibold))
                if let subtitle { Text(subtitle).font(.ui(12)).foregroundStyle(Theme.textSecondary) }
            }
            Spacer()
            IconButton(symbol: "xmark", help: L("Cerrar"), size: 28) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
    }
}

// MARK: - Atajos

struct ShortcutsSheet: View {
    static let groups: [(String, [(String, String)])] = [
        (L("Base de datos"), [
            (L("Abrir base de datos"), "⌘O"), (L("Guardar"), "⌘S"), (L("Guardar una copia como"), "⇧⌘S"),
            (L("Nueva base de datos"), "⇧⌘N"), (L("Cerrar base de datos"), "⌘W"), (L("Bloquear"), "⌘L"),
            (L("Bloquear todas"), "⇧⌘L"), (L("Cambiar a la base 1…9"), "⌘1…⌘9"), (L("Ajustes de la base de datos"), "⇧⌘,"), (L("Informe de contraseñas"), "⇧⌘R"),
            (L("Ajustes de la app"), "⌘,"), (L("Salir"), "⌘Q"),
        ]),
        (L("Entradas"), [
            (L("Nueva entrada"), "⌘N"), (L("Nuevo grupo"), "⌥⌘N"), (L("Editar entrada"), L("↩ o ⌘E")), (L("Mover a la papelera"), L("⌫ o ⌘⌫")),
            (L("Duplicar"), "⌘D"), ("Copiar usuario", "⌘B"), (L("Copiar contraseña"), "⌘C"), ("Copiar web", "⌘U"),
            ("Abrir web", "⇧⌘U"), (L("Copiar código 2FA"), "⌘T"), (L("Copiar contraseña y 2FA"), "⌘Y"),
            (L("Mostrar código 2FA"), "⇧⌘T"), (L("Ir al grupo de la entrada"), "⇧⌘J"),
            (L("Copiar contraseña y abrir web"), "⌥⌘U"), ("Copiar entrada", "⌥⌘C"), ("Pegar entrada", "⌥⌘V"),
            (L("Abrir en otra ventana"), "⌥⌘O"), (L("Historial"), "⇧⌘H"), (L("Seleccionar varias"), "⌘ clic · ⇧ clic"),
        ]),
        (L("Vista"), [
            (L("Ordenar grupos A-Z"), "⌘↓"), (L("Ordenar grupos Z-A"), "⌘↑"), (L("Mostrar u ocultar contraseñas"), "⇧⌘C"),
            (L("Mostrar u ocultar usuarios"), "⇧⌘B"), (L("Ir a los grupos"), "F1"), (L("Ir a las entradas"), "F2"),
            (L("Buscar"), L("⌘F o F3")), (L("Borrar la búsqueda"), "esc"), (L("Minimizar"), "⌘M"), (L("Ocultar ventana"), "⇧⌘M"),
            (L("Ver estos atajos"), "⌘/"), (L("Búsqueda rápida (en cualquier app)"), "⇧⌘P"),
        ]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeader(title: L("Atajos de teclado"))
            ScrollView {
                HStack(alignment: .top, spacing: 28) {
                    ForEach(Self.groups, id: \.0) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.0).font(.ui(12, .semibold)).foregroundStyle(Theme.textSecondary)
                            ForEach(group.1, id: \.0) { item in
                                HStack {
                                    Text(item.0).font(.ui(13))
                                    Spacer(minLength: 12)
                                    Kbd(text: item.0.hasPrefix(L("Búsqueda rápida")) ? (QuickSearchHotkey(rawValue: Preferences.quickSearchHotkey) ?? .shiftCommandP).label : item.1)
                                }
                            }
                        }
                        .frame(width: 230)
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 800, height: 600)
    }
}

// MARK: - Informe de contraseñas

struct ReportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let entries = model.vault.map(model.auditableEntries) ?? []
        let report = PasswordReport(entries: entries)
        VStack(alignment: .leading, spacing: 18) {
            SheetHeader(title: L("Informe de contraseñas"),
                        subtitle: report.issueCount == 0 ? L("Todo en orden: ninguna contraseña débil, repetida ni caducada.") : L("\(entries.count) entradas revisadas en este Mac. Nada sale del ordenador."))
            HStack(spacing: 10) {
                stat(L("Débiles"), report.weak.count, Theme.red)
                stat(L("Repetidas"), report.reused.count, Theme.amber)
                stat(L("Vacías"), report.empty.count, Theme.textSecondary)
                stat(L("Caducadas"), report.expired.count, Theme.textSecondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    section(L("Débiles"), report.weak)
                    section(L("Repetidas"), report.reused)
                    section(L("Sin contraseña"), report.empty)
                    section(L("Caducadas"), report.expired)
                }
            }
        }
        .padding(24)
        .frame(width: 560, height: 560)
    }

    private func stat(_ label: String, _ value: Int, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").font(.ui(22, .semibold)).foregroundStyle(value > 0 ? color : Theme.text)
            Text(label).font(.ui(12)).foregroundStyle(Theme.textSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.fill))
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [PasswordReport.Item]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.ui(12, .semibold)).foregroundStyle(Theme.textSecondary)
                ForEach(items) { item in
                    Button {
                        model.search = ""
                        model.sidebar = .all
                        model.selectedEntryID = item.entry.uuid
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            EntryIcon(entry: item.entry, size: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.entry.title.isEmpty ? L("Sin título") : item.entry.title).font(.ui(13, .medium))
                                Text(item.entry.userName).font(.ui(11)).foregroundStyle(Theme.textTertiary)
                            }
                            Spacer()
                            Badge(text: item.detail)
                        }
                        .padding(8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Código 2FA grande

struct TOTPSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 18) {
            SheetHeader(title: model.selectedEntry?.entry.title ?? L("Código 2FA"))
            if let entry = model.selectedEntry?.entry, let totp = TOTP.from(entry) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let remaining = totp.secondsRemaining(at: context.date)
                    VStack(spacing: 14) {
                        Text(totp.code(at: context.date))
                            .font(.mono(40, .medium))
                            .tracking(4)
                            .foregroundStyle(remaining <= 5 ? Theme.red : Theme.text)
                            .contentTransition(.numericText())
                        ProgressView(value: Double(remaining), total: Double(totp.period))
                            .tint(remaining <= 5 ? Theme.red : Theme.text)
                            .frame(width: 220)
                        Text("Caduca en \(remaining) s").font(.ui(12)).foregroundStyle(Theme.textSecondary)
                        Button(L("Copiar")) { model.copy(totp.code(), label: L("Código 2FA")) }
                            .buttonStyle(GButtonStyle(kind: .primary))
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 360)
    }
}

// MARK: - Ajustes de la base de datos

struct DatabaseSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var description = ""
    @State private var recycleBin = true
    @State private var historyLimit = 10
    @State private var unlimitedHistory = false
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var changingPassword = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetHeader(title: L("Ajustes de la base de datos"), subtitle: model.vault?.url.lastPathComponent)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    LabeledField("Nombre") { GField(focused: false) { TextField("", text: $name) } }
                    LabeledField(L("Descripción")) { GField(focused: false) { TextField(L("Opcional"), text: $description) } }
                    Toggle("Usar papelera (lo borrado se puede recuperar)", isOn: $recycleBin).toggleStyle(.switch).controlSize(.small)
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Historial ilimitado", isOn: $unlimitedHistory).toggleStyle(.switch).controlSize(.small)
                        if !unlimitedHistory {
                            Stepper("Guardar \(historyLimit) versiones por entrada", value: $historyLimit, in: 0...100).font(.ui(13))
                        }
                    }
                    HStack {
                        Spacer()
                        Button("Guardar cambios") {
                            model.updateDatabase(name: name, description: description, recycleBin: recycleBin, historyLimit: unlimitedHistory ? nil : historyLimit)
                            dismiss()
                        }
                        .buttonStyle(GButtonStyle(kind: .primary))
                        .disabled(changingPassword || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    Divider().padding(.vertical, 4)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Cambiar contraseña maestra").font(.ui(14, .semibold))
                        Text("En el móvil te pedirá la nueva la próxima vez. Antes de cambiarla se guarda una copia del archivo actual.")
                            .font(.ui(12)).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                        GField(focused: false) { SecureField("Nueva contraseña", text: $newPassword).font(.mono(13)) }
                        let strength = PasswordStrength.of(newPassword)
                        StrengthBar(fraction: newPassword.isEmpty ? 0 : strength.fraction, label: newPassword.count < 8 ? L("Mínimo 8 caracteres") : strength.label)
                        GField(focused: false) { SecureField("Repítela", text: $confirmPassword).font(.mono(13)) }
                        if !confirmPassword.isEmpty && confirmPassword != newPassword {
                            Text("No coinciden").font(.ui(12)).foregroundStyle(Theme.red)
                        }
                        HStack {
                            Spacer()
                            Button {
                                changingPassword = true
                                let password = newPassword
                                Task {
                                    let ok = await model.changeMasterPassword(to: password)
                                    changingPassword = false
                                    if ok { dismiss() }
                                }
                            } label: {
                                // Mismo ancho en los dos estados: el botón no cambia de tamaño al pulsarlo.
                                ZStack {
                                    Text("Cambiar contraseña").opacity(changingPassword ? 0 : 1)
                                    if changingPassword { ProgressView().controlSize(.small) }
                                }
                            }
                            .buttonStyle(GButtonStyle(kind: .secondary))
                            .disabled(changingPassword || newPassword.count < 8 || newPassword != confirmPassword)
                        }
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 480, height: 600)
        .interactiveDismissDisabled(changingPassword)
        .onAppear {
            guard let meta = model.vault?.content.database.meta else { return }
            name = model.vault?.name ?? ""
            description = meta.databaseDescription ?? ""
            recycleBin = meta.recycleBinEnabled ?? true
            switch meta.historyMaxItems {
            case .unlimited: unlimitedHistory = true
            case let .value(n): historyLimit = Int(n)
            case nil: historyLimit = 10
            }
        }
    }
}


// MARK: - Ajustes de la app (⌘,)
// La ventana y sus piezas (SettingsPage, SettingsSection, SettingsRow…) están en SettingsKit.swift.

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @State private var openLast = Preferences.openLastDatabase
    @State private var favicons = Preferences.showFavicons
    @State private var openAtLogin = AppModel.opensAtLogin
    @State private var hotkey = QuickSearchHotkey(rawValue: Preferences.quickSearchHotkey) ?? .shiftCommandP
    @State private var showShortcuts = false
    @State private var hotkeyError: String? = GlobalHotkey.failed.map { L("\($0.label) ya lo usa otra app o el sistema. Elige otro.") }
    @State private var revertedTo: QuickSearchHotkey?

    var body: some View {
        SettingsPage(title: L("General")) {
            SettingsSection("Al abrir") {
                SettingsToggle("Abrir la última base de datos al iniciar", isOn: $openLast)
                SettingsToggle("Abrir Hush al iniciar sesión en el Mac", isOn: $openAtLogin)
            }

            SettingsSection("Búsqueda rápida") {
                SettingsRow("Búsqueda rápida desde cualquier app", detail: "Abre una ventanita para buscar y copiar una contraseña sin salir de lo que estás haciendo.") {
                    SettingsMenu(title: L("Búsqueda rápida desde cualquier app"), selection: $hotkey,
                                 options: QuickSearchHotkey.allCases.map { ($0, $0.label) }, width: 110)
                }
                SettingsRow("Atajos de teclado", detail: "Todos los atajos de Hush en una lista.") {
                    Button("Ver atajos…") { showShortcuts = true }
                        .buttonStyle(GButtonStyle(compact: true))
                        .sheet(isPresented: $showShortcuts) { ShortcutsSheet() }
                }
            } footer: {
                if let hotkeyError {
                    Text(hotkeyError).foregroundStyle(Theme.red)
                }
            }

            SettingsSection("Logos") {
                SettingsToggle("Mostrar el logo de la web de cada entrada", detail: "Hush pide el logo directamente a cada web, sin pasar por otros servicios. Solo se envía el dominio, nunca tus datos.", isOn: $favicons)
                if favicons {
                    SettingsRow("Logos guardados") {
                        Button("Borrar") { FaviconStore.shared.clearCache() }
                            .buttonStyle(GButtonStyle(compact: true))
                    }
                }
            }

            UpdateSettings()

            SettingsSection("Bases de datos") {
                if model.recents.isEmpty {
                    SettingsRow("Ninguna")
                }
                ForEach(model.recents, id: \.self) { url in
                    SettingsRow(verbatim: url.deletingPathExtension().lastPathComponent,
                                detail: url.deletingLastPathComponent().path(percentEncoded: false).replacingOccurrences(of: NSHomeDirectory(), with: "~")) {
                        Button("Quitar") { model.removeRecent(url) }
                            .buttonStyle(GButtonStyle(compact: true))
                    }
                }
            }
        }
        .onChange(of: openLast) { _, v in Preferences.openLastDatabase = v }
        .onChange(of: hotkey) { _, v in
            guard v != revertedTo else { revertedTo = nil; return }  // Es la vuelta atrás de abajo: se mantiene el aviso.
            if GlobalHotkey.register(v) {
                Preferences.quickSearchHotkey = v.rawValue
                hotkeyError = nil
            } else {
                // Se vuelve al atajo que funcionaba y se explica por qué.
                hotkeyError = L("\(v.label) ya lo usa otra app o el sistema. Elige otro.")
                let previous = QuickSearchHotkey(rawValue: Preferences.quickSearchHotkey) ?? .shiftCommandP
                GlobalHotkey.register(previous)
                revertedTo = previous
                hotkey = previous
            }
        }
        .onChange(of: openAtLogin) { _, v in
            do { try AppModel.setOpensAtLogin(v) } catch {
                model.alert = AppModel.AlertMessage(title: L("No se ha podido cambiar"), message: error.localizedDescription)
                openAtLogin = AppModel.opensAtLogin
            }
        }
        .onChange(of: favicons) { _, v in
            Preferences.showFavicons = v
            if !v { FaviconStore.shared.clearCache() }
        }
    }
}

struct SecuritySettings: View {
    @Environment(AppModel.self) private var model
    @State private var autoLock = Preferences.autoLockMinutes
    @State private var clipboard = Preferences.clipboardSeconds
    @State private var touchID = Preferences.touchIDEnabled
    @State private var masterDays = Preferences.masterPasswordDays
    @State private var lockOnSleep = Preferences.lockOnSleep

    var body: some View {
        SettingsPage(title: L("Seguridad")) {
            SettingsSection("Bloqueo") {
                SettingsRow("Bloquear si no usas el Mac durante") {
                    SettingsMenu(title: L("Bloquear si no usas el Mac durante"), selection: $autoLock, options: [(1, L("1 minuto")), (5, L("5 minutos")), (15, L("15 minutos")), (60, L("1 hora")), (0, L("Nunca"))])
                }
                SettingsToggle("Bloquear al dormir o bloquear la pantalla", isOn: $lockOnSleep)
                SettingsRow("Borrar el portapapeles tras", detail: "Lo que copias de Hush se borra solo pasado este tiempo.") {
                    SettingsMenu(title: L("Borrar el portapapeles tras"), selection: $clipboard, options: [(15, L("15 segundos")), (30, L("30 segundos")), (60, L("1 minuto")), (0, L("Nunca"))])
                }
            }

            SettingsSection("Touch ID") {
                SettingsToggle("Recordar la contraseña maestra con Touch ID", isOn: $touchID)
                    .disabled(!QuickUnlock.isAvailable)
                SettingsRow("Pedir la contraseña maestra cada") {
                    SettingsMenu(title: L("Pedir la contraseña maestra cada"), selection: $masterDays, options: [(0, L("Nunca")), (7, L("7 días")), (14, L("14 días")), (30, L("30 días"))])
                }
                .disabled(!touchID)
            } footer: {
                Text(QuickUnlock.isAvailable
                     ? "La clave se guarda cifrada en el Secure Enclave del Mac y solo se abre con tu huella. Si cambias las huellas, se pide de nuevo la contraseña."
                     : "Este Mac no tiene Touch ID disponible.")
            }
        }
        .onChange(of: autoLock) { _, v in Preferences.autoLockMinutes = v }
        .onChange(of: clipboard) { _, v in Preferences.clipboardSeconds = v }
        .onChange(of: lockOnSleep) { _, v in Preferences.lockOnSleep = v }
        .onChange(of: masterDays) { _, v in Preferences.masterPasswordDays = v }
        .onChange(of: touchID) { _, enabled in
            Preferences.touchIDEnabled = enabled
            if !enabled { for url in model.recents { QuickUnlock.forget(url) } }
            else if let vault = model.vault { try? QuickUnlock.enroll(vault.unlock, for: vault.url) }
        }
    }
}

struct BackupSettings: View {
    var body: some View {
        SettingsPage(title: L("Copias")) {
            SettingsSection("Copias de seguridad") {
                SettingsRow("Copia antes de cada guardado", detail: "Antes de cada guardado se copia la versión anterior del archivo. Se guardan las 30 últimas de cada base de datos, fuera de iCloud.") {
                    Button("Abrir en Finder") {
                        let dir = BackupStore.default.directory
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(dir)
                    }
                    .buttonStyle(GButtonStyle(compact: true))
                }
            }
        }
    }
}

struct AppearanceSettings: View {
    @Environment(AppModel.self) private var model
    @State private var mode = Preferences.appearance
    @State private var hideDock = Preferences.hideDockIcon

    var body: some View {
        @Bindable var model = model
        SettingsPage(title: L("Apariencia")) {
            SettingsSection("Colores") {
                SettingsRow("Tema", detail: "Claro u oscuro. «Sistema» sigue el ajuste del Mac.") {
                    SettingsMenu(title: L("Tema"), selection: $mode, options: AppearanceMode.allCases.map { ($0, $0.label) })
                }
            }

            SettingsSection("Ventana") {
                SettingsToggle("Icono en la barra de menús", isOn: $model.menuBarIcon)
                    .disabled(hideDock)
                SettingsToggle("Ocultar el icono del Dock", isOn: $hideDock)
                SettingsToggle("Mantener la ventana encima de todo", isOn: $model.alwaysOnTop)
            } footer: {
                Text(hideDock ? "Sin icono en el Dock, Hush se abre desde la barra de menús o con el atajo de búsqueda rápida." : "Con el icono de la barra de menús, cerrar la ventana no cierra Hush.")
            }
        }
        .onChange(of: mode) { _, v in
            Preferences.appearance = v
            AppModel.applyAppearance(v)
        }
        .onChange(of: hideDock) { _, v in
            Preferences.hideDockIcon = v
            if v { model.menuBarIcon = true }
            AppModel.applyDockIcon(hidden: v)
        }
    }
}

struct AuditSettings: View {
    @Environment(AppModel.self) private var model
    @State private var breaches = Preferences.checkBreaches
    @State private var twoFactor = Preferences.check2FA
    @State private var simpleLoginKey = SimpleLogin.apiKey ?? ""
    @FocusState private var keyFocused: Bool

    var body: some View {
        SettingsPage(title: L("Auditoría")) {
            SettingsSection("Revisiones") {
                SettingsToggle("Comprobar si las contraseñas han salido en filtraciones",
                               detail: "Usa Have I Been Pwned. Tu contraseña nunca sale del Mac: solo se envían los 5 primeros caracteres de su huella cifrada y la comparación se hace aquí.",
                               isOn: $breaches)
                SettingsToggle("Avisar de webs que permiten 2FA y no lo tienes",
                               detail: "Se descarga una vez por semana la lista pública de 2fa.directory. No se envía nada tuyo.",
                               isOn: $twoFactor)
            }

            SettingsSection("Alias de email (SimpleLogin)", footer: "Con la clave, el editor muestra un botón @ junto al usuario para crear un email distinto para cada web. La clave se guarda en el llavero del Mac. La sacas en app.simplelogin.io → API Keys.") {
                HStack(spacing: 10) {
                    GField(focused: keyFocused) {
                        SecureField("Clave de la API", text: $simpleLoginKey)
                            .focused($keyFocused)
                            .onSubmit { SimpleLogin.apiKey = simpleLoginKey }
                    }
                    Button("Guardar clave") { SimpleLogin.apiKey = simpleLoginKey }
                        .buttonStyle(GButtonStyle(compact: true))
                        .disabled(simpleLoginKey == (SimpleLogin.apiKey ?? ""))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        }
        .onChange(of: breaches) { _, v in
            Preferences.checkBreaches = v
            if v { model.scheduleAuditChecks() } else { AuditServices.shared.reset() }
            model.invalidateAudit()
        }
        .onChange(of: twoFactor) { _, v in
            Preferences.check2FA = v
            if v { AuditServices.shared.loadTwoFactorList() }
            model.invalidateAudit()
        }
    }
}
