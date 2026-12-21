import AppKit
import BovedaCore
import Sparkle
import SwiftUI

/// Actualizaciones con Sparkle, como en T3 Code: Hush mira si hay versión nueva como mucho una vez por hora (al
/// abrirse, mientras está abierto y al despertar el Mac). Con la descarga automática activada la baja en segundo
/// plano y aparece «Reiniciar para actualizar»; sin ella, en vez de la ventana de Sparkle sale un aviso discreto
/// («Actualizar a Hush X»). Si no reinicias, se instala sola la próxima vez que salgas de Hush. Mientras una versión
/// espera al reinicio no se buscan otras (Sparkle retiene esa sesión): la siguiente llega después de reiniciar.
///
/// Seguridad: la versión y el propio appcast van firmados con EdDSA (`SUPublicEDKey`, `SURequireSignedFeed`) y la
/// firma se comprueba antes de abrir el archivo (`SUVerifyUpdateBeforeExtraction`); además la app va firmada con
/// Developer ID y notarizada. Sparkle nunca instala una versión más vieja que la actual, y las críticas no se
/// quedan en el aviso discreto: las enseña Sparkle. No se reinicia con una entrada a medio editar (ese borrador
/// aún no está en la base). Solo se activa en las versiones publicadas: las compilaciones locales no traen ni la
/// clave ni la dirección.
@MainActor @Observable
final class Updates: NSObject {
    static let shared = Updates()

    /// Cada cuánto se mira si hay versión nueva (también `SUScheduledCheckInterval` en el Info.plist).
    static let interval: TimeInterval = 60 * 60

    enum Status: Equatable {
        case idle
        /// Hay versión nueva y no se descarga sola: el botón abre la ventana de Sparkle para instalarla.
        case available(String)
        /// Descargada y con la firma comprobada: el botón reinicia Hush con la versión nueva.
        case ready(String)
    }

    private(set) var status = Status.idle {
        // Insignia en el Dock mientras hay algo pendiente, como pide la guía de avisos discretos de Sparkle.
        didSet { NSApp?.dockTile.badgeLabel = status == .idle ? nil : "1" }
    }
    /// Sparkle no deja buscar mientras tiene una sesión abierta (por ejemplo, una versión esperando al reinicio).
    private(set) var canCheck = false
    /// Copia de los ajustes de Sparkle para que la interfaz se redibuje; quien los guarda es Sparkle.
    private(set) var checksAutomatically = false
    private(set) var downloadsAutomatically = false
    private(set) var canDownloadAutomatically = false
    private(set) var lastCheck: Date?

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var installNow: (() -> Void)?
    @ObservationIgnored private var wakeCheck: DispatchWorkItem?
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?

    var isAvailable: Bool { controller != nil }

    private override init() {
        super.init()
        #if DEBUG
        // Solo en la versión de pruebas, para revisar el aviso sin publicar nada:
        // HUSH_TEST_UPDATE=ready:9.9.9 (descargada) o available:9.9.9 (sin descargar). El botón no hace nada.
        if let test = ProcessInfo.processInfo.environment["HUSH_TEST_UPDATE"], let colon = test.firstIndex(of: ":") {
            let version = String(test[test.index(after: colon)...])
            status = test.hasPrefix("ready") ? .ready(version) : .available(version)
        }
        #endif
        let info = Bundle.main.infoDictionary ?? [:]
        guard info["SUPublicEDKey"] is String, info["SUFeedURL"] is String else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        canCheckObservation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { updater, _ in
            let can = updater.canCheckForUpdates
            DispatchQueue.main.async { MainActor.assumeIsolated { Updates.shared.canCheck = can } }
        }
        refresh()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Updates.shared.scheduleWakeCheck() }
        }
    }

    /// Búsqueda pedida por el usuario: la ventana de Sparkle dice si hay algo nuevo o si ya está al día.
    func check() { controller?.checkForUpdates(nil) }

    /// El botón: reinicia con la versión ya descargada o, si no se descargó sola, abre la ventana para instalarla.
    /// Al reiniciar, Hush sale como siempre: termina de guardar y, si un guardado falla, no sale (ver AppDelegate).
    func install() {
        if case .ready = status, let installNow {
            if let model = AppModel.shared, model.editing != nil {
                model.showMainWindow()
                model.alert = AppModel.AlertMessage(title: L("Termina la edición para actualizar"),
                                                    message: L("Guarda o cancela los cambios de la entrada que estás editando y vuelve a pulsar «Reiniciar para actualizar»."))
                return
            }
            installNow()
        } else {
            check()
        }
    }

    /// Repite `action` cuando no quede ninguna entrada a medio editar.
    private static func whenNotEditing(_ model: AppModel, _ action: @escaping () -> Void) {
        withObservationTracking { _ = model.editing } onChange: {
            Task { @MainActor in
                if model.editing == nil { action() } else { whenNotEditing(model, action) }
            }
        }
    }

    func setChecksAutomatically(_ on: Bool) {
        controller?.updater.automaticallyChecksForUpdates = on
        refresh()
    }

    func setDownloadsAutomatically(_ on: Bool) {
        controller?.updater.automaticallyDownloadsUpdates = on
        refresh()
    }

    private func refresh() {
        guard let updater = controller?.updater else { return }
        checksAutomatically = updater.automaticallyChecksForUpdates
        downloadsAutomatically = updater.automaticallyDownloadsUpdates
        canDownloadAutomatically = updater.allowsAutomaticUpdates
        lastCheck = updater.lastUpdateCheckDate
    }

    /// Al despertar el Mac, si hace más de una hora de la última búsqueda, se vuelve a mirar. Se espera un poco
    /// a que vuelva la red, y varios despertares seguidos cuentan como uno.
    private func scheduleWakeCheck() {
        wakeCheck?.cancel()
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                let updates = Updates.shared
                guard let updater = updates.controller?.updater, updates.status == .idle,
                      updater.automaticallyChecksForUpdates, updater.canCheckForUpdates, !updater.sessionInProgress else { return }
                if let last = updater.lastUpdateCheckDate, Date().timeIntervalSince(last) < Self.interval { return }
                updater.checkForUpdatesInBackground()
            }
        }
        wakeCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: work)
    }
}

extension Updates: SPUUpdaterDelegate {
    /// Descargada en segundo plano y comprobada: en vez de esperar a que salgas, se ofrece reiniciar ya.
    /// Si no lo haces, Sparkle la instala igualmente al salir de Hush.
    /// Una crítica no se queda en el aviso discreto: con `false`, Sparkle sigue su ciclo y la enseña él.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        guard !item.isCriticalUpdate else { return false }
        installNow = immediateInstallHandler
        status = .ready(item.displayVersionString)
        refresh()  // La sesión queda retenida: sin esto, «Última búsqueda» no se pondría al día hasta reiniciar.
        return true
    }

    /// Cualquier reinicio para instalar (el botón o la ventana de Sparkle) espera si hay una entrada a medio editar:
    /// ese borrador solo vive en el editor y se perdería. Sparkle lo pregunta una vez; se reanuda al guardar o cancelar.
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard let model = AppModel.shared, model.editing != nil else { return false }
        model.showMainWindow()
        model.alert = AppModel.AlertMessage(title: L("Termina la edición para actualizar"),
                                            message: L("Hush se reiniciará con la versión nueva en cuanto guardes o canceles los cambios de la entrada que estás editando."))
        Self.whenNotEditing(model, installHandler)
        return true
    }

    /// El ciclo terminó: si había una versión esperando, ya no vale (se instaló, se canceló o falló el instalador)
    /// y el botón no puede quedarse sin hacer nada.
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        if case .ready = status {
            installNow = nil
            status = .idle
        }
        refresh()
    }
}

extension Updates: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Las búsquedas automáticas no abren ventanas: sale el botón. Las críticas, en cambio, sí se enseñan en primer plano.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        update.isCriticalUpdate
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate, status == .idle else { return }
        status = .available(update.displayVersionString)
        refresh()
    }

    func standardUserDriverWillFinishUpdateSession() {
        if case .available = status { status = .idle }
        refresh()
    }
}

/// «Buscar actualizaciones…» en el menú de la app y, si hay una versión nueva, la opción de instalarla.
struct UpdateCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            let updates = Updates.shared
            if updates.isAvailable {
                switch updates.status {
                case let .ready(version):
                    Button(L("Reiniciar para actualizar a Hush \(version)")) { updates.install() }
                case let .available(version):
                    Button(L("Actualizar a Hush \(version)…")) { updates.install() }
                case .idle:
                    EmptyView()
                }
                Button(L("Buscar actualizaciones…")) { updates.check() }
                    .disabled(!updates.canCheck)
            }
        }
    }
}

/// Aviso de versión nueva, abajo en la barra lateral y en el panel de la barra de menús. No sale si no hay nada.
struct UpdateBanner: View {
    var padding: CGFloat = 0
    var onInstall: () -> Void = {}
    @State private var hovering = false

    var body: some View {
        let updates = Updates.shared
        switch updates.status {
        case .idle:
            EmptyView()
        case let .ready(version):
            banner(title: L("Reiniciar para actualizar"), detail: L("Hush \(version) está listo"), symbol: "arrow.clockwise")
        case let .available(version):
            banner(title: L("Actualizar a Hush \(version)"), detail: L("Hay una versión nueva"), symbol: "arrow.down")
        }
    }

    private func banner(title: String, detail: String, symbol: String) -> some View {
        Button {
            onInstall()
            Updates.shared.install()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Theme.iconBlue))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).font(.ui(13, .medium)).foregroundStyle(Theme.text)
                    Text(verbatim: detail).font(.ui(11.5)).foregroundStyle(Theme.textSecondary)
                }
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hovering ? Theme.hover : Theme.background))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(title). \(detail)"))
        .padding(padding)
    }
}

/// Apartado «Actualizaciones» de Ajustes › General.
struct UpdateSettings: View {
    var body: some View {
        let updates = Updates.shared
        if updates.isAvailable {
            SettingsSection("Actualizaciones", footer: "Cada versión va firmada y Hush comprueba la firma antes de abrirla; si no coincide, no se instala.") {
                SettingsToggle("Buscar actualizaciones automáticamente", detail: "Como mucho una vez por hora: al abrir Hush, mientras está abierto y al despertar el Mac.",
                               isOn: Binding(get: { updates.checksAutomatically }, set: { updates.setChecksAutomatically($0) }))
                SettingsToggle("Descargar e instalar automáticamente", detail: "Se descarga en segundo plano y se instala al reiniciar Hush. Si no, te avisa y tú decides.",
                               isOn: Binding(get: { updates.downloadsAutomatically }, set: { updates.setDownloadsAutomatically($0) }))
                    .disabled(!updates.canDownloadAutomatically)
                SettingsRow(verbatim: L("Hush \(Bundle.main.shortVersion)"), detail: updates.lastCheck.map { L("Última búsqueda: \($0.formatted(.relative(presentation: .named).locale(appLocale)))") }) {
                    if case .ready = updates.status {
                        Button(L("Reiniciar para actualizar")) { updates.install() }
                            .buttonStyle(GButtonStyle(kind: .primary, compact: true))
                    } else {
                        Button(L("Buscar ahora")) { updates.check() }
                            .buttonStyle(GButtonStyle(compact: true))
                            .disabled(!updates.canCheck)
                    }
                }
            }
        }
    }
}

extension AppModel {
    /// Pregunta si se sale perdiendo la entrada a medio editar. `true`: salir; `false`: seguir editando.
    func confirmDiscardingEditForQuit() -> Bool {
        showMainWindow()
        let alert = NSAlert()
        alert.messageText = L("Tienes una entrada a medio editar")
        alert.informativeText = L("Si sales ahora, se pierden los cambios que no has guardado.")
        alert.addButton(withTitle: L("Seguir editando"))
        alert.addButton(withTitle: L("Salir sin guardar"))
        return alert.runModal() == .alertSecondButtonReturn
    }
}

extension Bundle {
    var shortVersion: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
}
