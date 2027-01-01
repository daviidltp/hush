import AppKit
import Security
import BovedaCore
import Darwin
import KDBXKit

/// Autorrelleno en el navegador, como Bitwarden: la extensión habla con `hush-bridge` (mensajería nativa)
/// y el puente reenvía cada mensaje a la app por un socket local.
///
/// Seguridad:
/// - El socket solo lo puede abrir tu usuario (permisos 0600) y la app solo acepta al puente que va dentro de Hush.
/// - Cada navegador se empareja una vez: Hush pregunta antes de darle nada.
/// - Las contraseñas solo se dan para la web en la que estás, salvo que elijas otra a mano en la extensión.
@MainActor
final class BrowserBridge {
    static let shared = BrowserBridge()

    static let hostName = Bundle.main.bundleIdentifier == "com.david.boveda.dev" ? "com.david.hush.dev" : "com.david.hush"
    static let chromiumExtensionID = "jkldoamenpoepbimegeedoneeojddkoi"
    static let firefoxExtensionID = "hush@davidlopez.app"

    static var supportFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Hush", directoryHint: .isDirectory)
    }
    static var socketURL: URL { supportFolder.appending(path: "\(Bundle.main.bundleIdentifier ?? "hush").sock") }
    static var bridgeURL: URL { Bundle.main.bundleURL.appending(path: "Contents/MacOS/hush-bridge") }
    /// Carpeta fija con la extensión, para cargarla en el navegador.
    static var extensionFolder: URL { supportFolder.appending(path: "Extension", directoryHint: .isDirectory) }

    private var listener: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var pairing: Set<String> = []
    /// Última contraseña del generador de la ventanita: «Copiar» copia esta, no cualquier texto que mande la extensión.
    private var lastGenerated: String?

    // MARK: Arranque

    func start() {
        installExtensionFiles()
        installHostManifests()
        Self.forgetUnused()
        listen()
    }

    private func listen() {
        let path = Self.socketURL.path
        try? FileManager.default.createDirectory(at: Self.supportFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(Self.supportFolder.path, 0o700)
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { close(fd); return }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) } }
        guard bound == 0, chmod(path, 0o600) == 0, Darwin.listen(fd, 8) == 0 else { close(fd); return }
        listener = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .userInitiated))
        source.setEventHandler {
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            guard Self.peerIsOurBridge(client) else { close(client); return }
            BridgeConnection(fd: client).start()
        }
        source.resume()
        acceptSource = source
    }

    /// Solo se acepta al `hush-bridge` de esta misma app, ejecutado por tu usuario.
    nonisolated private static func peerIsOurBridge(_ fd: Int32) -> Bool {
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { return false }
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0 else { return false }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
        let peer = URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path
        let ours = Bundle.main.bundleURL.appending(path: "Contents/MacOS/hush-bridge").resolvingSymlinksInPath().path
        guard peer == ours else { return false }
        // Cualquier programa podría ejecutar hush-bridge y hablar por él: solo vale si lo ha abierto un navegador.
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        let parent = pid_t(info.pbi_ppid)
        // Tampoco basta con que el padre sea un navegador: con ciertas opciones de arranque un navegador auténtico
        // puede lanzar un programa intermedio que ejecute hush-bridge con otra entrada. Por eso, además, la entrada
        // y la salida del puente tienen que ser tuberías cuyo otro extremo esté en ese mismo navegador.
        return parentIsBrowser(parent) && stdioConnects(pid, to: parent)
    }

    /// Tuberías abiertas por un proceso: descriptor → (este extremo, el otro extremo).
    nonisolated private static func pipes(of pid: pid_t) -> [Int32: (handle: UInt64, peer: UInt64)] {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return [:] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 32)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
        guard got > 0 else { return [:] }
        var result: [Int32: (UInt64, UInt64)] = [:]
        let size = Int32(MemoryLayout<pipe_fdinfo>.size)
        for fd in fds.prefix(Int(got) / stride) where fd.proc_fdtype == PROX_FDTYPE_PIPE {
            var info = pipe_fdinfo()
            if proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDPIPEINFO, &info, size) == size {
                result[fd.proc_fd] = (info.pipeinfo.pipe_handle, info.pipeinfo.pipe_peerhandle)
            }
        }
        return result
    }

    nonisolated private static func stdioConnects(_ pid: pid_t, to parent: pid_t) -> Bool {
        let bridge = pipes(of: pid)
        guard let input = bridge[STDIN_FILENO], let output = bridge[STDOUT_FILENO] else { return false }
        let browserEnds = Set(pipes(of: parent).values.map(\.handle))
        return browserEnds.contains(input.peer) && browserEnds.contains(output.peer)
    }

    /// Equipos de desarrollador (Apple) de los navegadores admitidos. Se exige su firma, no solo el nombre:
    /// cualquiera puede llamar «Google Chrome» a un programa, pero no firmarlo con el equipo de Google.
    nonisolated private static let browserTeams = [
        "EQHXZ8M8AV", // Google (Chrome)
        "KL8N8XSYF4", // Brave
        "UBF8T346G9", // Microsoft (Edge)
        "43AQ936H96", // Mozilla (Firefox)
        "9V5K9TP787", // Zen
        "S6N382Y83G", // The Browser Company (Arc, Dia)
        "4XF3XNRN6Y", // Vivaldi
        "A2P9LX4JPN", // Opera
        "S4Q33XPHB4", // imput (Helium)
    ]

    nonisolated private static func parentIsBrowser(_ pid: pid_t) -> Bool {
        guard pid > 1 else { return false }
        let teams = browserTeams.map { "certificate leaf[subject.OU] = \"\($0)\"" }.joined(separator: " or ")
        // De Ardia solo vale el navegador: su orden para agentes lleva la misma firma.
        return isSigned(pid, "anchor apple generic and (\(teams))") || isSigned(pid, Ardia.browser)
    }

    /// Si un proceso en marcha cumple un requisito de firma.
    nonisolated static func isSigned(_ pid: pid_t, _ rule: String) -> Bool {
        var code: SecCode?
        let attributes = [kSecGuestAttributePid: pid] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else { return false }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    // MARK: Instalación en los navegadores

    /// Navegadores basados en Chrome: carpeta de datos dentro de «Application Support».
    private static let chromiumFolders = [
        "Google/Chrome", "Google/Chrome Beta", "Google/Chrome Canary", "Chromium", "BraveSoftware/Brave-Browser",
        "Microsoft Edge", "Vivaldi", "Arc/User Data", "Dia/User Data", "Comet", "com.operasoftware.Opera",
        "net.imput.helium", "com.ardia.browser/Chromium",
    ]
    /// Firefox y derivados (Zen, LibreWolf…) leen la carpeta de Mozilla.
    private static let firefoxFolders = ["Mozilla", "zen", "librewolf", "Waterfox"]

    /// Se repite al abrir Ajustes → Navegadores, por si has instalado o abierto un navegador después que Hush.
    func installHostManifests() {
        let support = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support")
        let bridge = Self.bridgeURL.path
        guard FileManager.default.isExecutableFile(atPath: bridge) else { return }
        let chromium: [String: Any] = [
            "name": Self.hostName, "description": "Hush", "path": bridge, "type": "stdio",
            "allowed_origins": ["chrome-extension://\(Self.chromiumExtensionID)/"],
        ]
        let firefox: [String: Any] = [
            "name": Self.hostName, "description": "Hush", "path": bridge, "type": "stdio",
            "allowed_extensions": [Self.firefoxExtensionID],
        ]
        func write(_ manifest: [String: Any], into folder: URL) {
            let dir = folder.appending(path: "NativeMessagingHosts", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            guard let data = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .withoutEscapingSlashes]) else { return }
            try? data.write(to: dir.appending(path: "\(Self.hostName).json"), options: .atomic)
        }
        for name in Self.chromiumFolders {
            let folder = support.appending(path: name, directoryHint: .isDirectory)
            if FileManager.default.fileExists(atPath: folder.path) { write(chromium, into: folder) }
        }
        // Una Ardia aparte, con su propia carpeta de datos.
        for folder in Ardia.openFolders() { write(chromium, into: URL(fileURLWithPath: folder).appending(path: "Chromium", directoryHint: .isDirectory)) }
        let firefoxInstalled = Self.firefoxFolders.contains { FileManager.default.fileExists(atPath: support.appending(path: $0).path) }
        if firefoxInstalled {
            // Firefox (y Zen) buscan siempre en «Mozilla», aunque guarden sus perfiles en otra carpeta.
            write(firefox, into: support.appending(path: "Mozilla", directoryHint: .isDirectory))
        }
    }

    /// Copia la extensión que va dentro de la app a una carpeta fija (la que se carga en el navegador).
    private func installExtensionFiles() {
        guard let bundled = Bundle.main.resourceURL?.appending(path: "Extension", directoryHint: .isDirectory),
              FileManager.default.fileExists(atPath: bundled.path) else { return }
        let target = Self.extensionFolder
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.createDirectory(at: Self.supportFolder, withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: bundled, to: target)
    }

    // MARK: Navegadores emparejados

    private static let pairedKey = "browserClients"
    private static let lastUsedKey = "browserClientsLastUsed"

    static var paired: PairedBrowsers {
        get {
            PairedBrowsers(names: UserDefaults.standard.dictionary(forKey: pairedKey) as? [String: String] ?? [:],
                           lastUsed: UserDefaults.standard.dictionary(forKey: lastUsedKey) as? [String: Date] ?? [:])
        }
        set {
            UserDefaults.standard.set(newValue.names, forKey: pairedKey)
            UserDefaults.standard.set(newValue.lastUsed, forKey: lastUsedKey)
        }
    }

    /// Desconecta los navegadores que llevan 30 días sin usar Hush. Si se indica uno, antes de apuntar que la está
    /// usando se comprueba que no haya caducado.
    static func forgetUnused(using client: String? = nil) {
        let saved = paired
        var browsers = saved
        browsers.removeUnused()
        if let client { browsers.markUsed(client) }
        if browsers != saved { paired = browsers }
    }

    /// Código corto que la extensión enseña igual, para comprobar que es ella la que pide permiso.
    static func code(for client: String) -> String {
        let hex = client.uppercased().filter(\.isHexDigit)
        return hex.prefix(4) + "-" + hex.dropFirst(4).prefix(4)
    }

    // MARK: Peticiones

    func handle(_ message: [String: Any], browser: String, connection: UUID) async -> [String: Any] {
        guard let type = message["type"] as? String, let client = message["client"] as? String, client.count >= 16 else {
            return ["error": "bad-request"]
        }
        Self.forgetUnused(using: client)
        if type == "pair" { return await pair(client, browser: browser) }
        guard Self.paired.names[client] != nil else { return ["error": "unpaired"] }
        guard let model = AppModel.shared else { return ["error": "offline"] }
        if type == "unlock" {
            // Igual que «Desbloquear» en la barra de menús: pide la huella directamente y, si no hay
            // o se cancela, abre la ventana con la contraseña.
            if model.openVaults.isEmpty { Task { _ = await model.unlockFromMenuBar() } }
            return ["ok": true]
        }
        if type == "status" { return ["locked": model.openVaults.isEmpty] }
        if type == "agent-bind" {
            guard let token = message["token"] as? String, let tab = message["tabId"] as? Int,
                  agentTabs.bind(token, to: .init(connection: connection, client: client, tabID: tab))
            else { return ["error": "bad-tab"] }
            return ["ok": true]
        }
        if type == "agent-reply" {
            guard let request = message["request"] as? String, let pending = requests[request],
                  pending.destination.connection == connection, pending.destination.client == client
            else { return ["error": "bad-request"] }
            requests.removeValue(forKey: request)?.continuation.resume(returning: message)
            return ["ok": true]
        }
        // Guardar lo que escribes en una web: funciona también con Hush bloqueada (lo dice la respuesta).
        switch type {
        case "site": return site(message)
        case "save-settings": return saveSettings(message)
        // La extensión solo toca navigator.credentials si este ajuste está activado.
        case "passkey-settings": return ["enabled": Preferences.passkeysEnabled]
        case "save-never": return neverSave(message)
        case "site-settings": return siteSettings(message)
        case "site-disable": return setSiteDisabled(message)
        case "save-check": return saveCheck(message, model: model)
        case "save-unlock": return await unlockForSave(model: model)
        case "save-login": return await saveLogin(message, model: model)
        default: break
        }
        guard !model.openVaults.isEmpty else { return ["locked": true] }

        switch type {
        case "passkey-create", "passkey-get":
            return await passkey(type, message, model: model)
        case "list":
            let page = message["url"] as? String ?? ""
            let related = Preferences.relatedSites
            // El logo de la web de cada cuenta (de la caché de Hush), hasta ~300 KB por respuesta: el navegador
            // no acepta mensajes de más de 1 MB.
            var iconBytes = 0
            return ["entries": entries(in: model, annotate: { vault, entry in
                var extra: [String: Any] = [:]
                // De una web asociada: con el host guardado, para enseñarlo antes de elegir.
                if related, let via = BrowserMatch.relatedHost(page: page, entry: entry, resolve: { vault.resolve($0) }) { extra["via"] = via }
                if iconBytes < 300_000, let icon = FaviconStore.shared.dataURL(for: vault.resolve(entry.url)) {
                    iconBytes += icon.utf8.count
                    extra["icon"] = icon
                }
                return extra
            }) { vault, entry in BrowserMatch.matches(page: page, entry: entry, related: related, resolve: { vault.resolve($0) }) }]
        case "all":
            return ["entries": entries(in: model) { _, _ in true }]
        // Tarjetas e identidades para los formularios de pago y de datos personales: sin ningún dato
        // secreto (de la tarjeta, solo la marca y las cuatro últimas cifras).
        case "cards", "identities":
            return ["entries": formEntries(type == "cards" ? .card : .identity, in: model)]
        case "fill-card", "fill-identity":
            // Los datos completos (número, CVV) solo salen al elegir la tarjeta en la lista.
            let kind: EntryKind = type == "fill-card" ? .card : .identity
            guard let (vault, entry) = locate(message, in: model, kind: kind) else { return ["error": "not-found"] }
            let page = (message["url"] as? String ?? "").lowercased()
            // Una tarjeta nunca se escribe en una página sin cifrar.
            if kind == .card, !page.hasPrefix("https://") { return ["error": "insecure-page"] }
            model.noteActivity()
            AppModel.markUsed(entry.uuid, in: vault.url)
            let resolve: (String) -> String = { vault.resolve($0) }
            return ["values": kind == .card ? FormFill.card(entry, resolve: resolve) : FormFill.identity(entry, resolve: resolve)]
        case "search":
            let terms = (message["query"] as? String ?? "").lowercased().split(separator: " ").map(String.init)
            guard !terms.isEmpty else { return ["entries": []] }
            return ["entries": Array(entries(in: model) { _, entry in
                let text = [entry.title, entry.userName, entry.url].joined(separator: " ").lowercased()
                return terms.allSatisfy(text.contains)
            }.prefix(40))]
        case "generate":
            let password = PasswordGenerator.generate(Preferences.generator)
            lastGenerated = password
            return ["password": password]
        case "copy-generated":
            guard let password = lastGenerated else { return ["error": "not-found"] }
            Clipboard.copy(password, clearAfter: Preferences.clipboardSeconds)
            return ["ok": true]
        case "reveal":
            // Solo la ventanita (background.js no lo acepta de las webs) y solo al pulsar el ojo.
            guard let (vault, entry) = locate(message, in: model) else { return ["error": "not-found"] }
            model.noteActivity()
            return ["password": vault.resolve(entry.string(FieldKey.password))]
        case "fill", "copy":
            guard let found = locate(message, in: model) else { return ["error": "not-found"] }
            let (vault, entry) = found
            let page = message["url"] as? String ?? ""
            // Desde la página solo se rellena si la web coincide; desde la ventanita de la extensión, lo que elijas.
            let explicit = message["explicit"] as? Bool ?? false
            guard explicit || BrowserMatch.matches(page: page, entry: entry, related: Preferences.relatedSites, resolve: { vault.resolve($0) }) else { return ["error": "wrong-site"] }
            // Ni eligiéndola a mano: una contraseña de https no se escribe en una página sin cifrar.
            if type == "fill", explicit, page.lowercased().hasPrefix("http:"),
               !BrowserMatch.urls(of: entry).contains(where: { vault.resolve($0).lowercased().hasPrefix("http:") }) {
                return ["error": "insecure-page"]
            }
            model.noteActivity()
            AppModel.markUsed(entry.uuid, in: vault.url)
            let user = vault.resolve(entry.userName), password = vault.resolve(entry.string(FieldKey.password))
            if type == "copy" {
                switch message["field"] as? String {
                case "user": Clipboard.copy(user, clearAfter: Preferences.clipboardSeconds)
                case "totp":
                    guard let totp = TOTP.from(entry) else { return ["error": "no-totp"] }
                    Clipboard.copy(totp.code(), clearAfter: Preferences.clipboardSeconds)
                // Campos personalizados (los mismos que enseña la ficha de la cuenta en Hush).
                case "custom":
                    guard let name = message["name"] as? String, entry.customFields.contains(where: { $0.key == name }) else { return ["error": "not-found"] }
                    Clipboard.copy(vault.resolve(entry.string(name)), clearAfter: Preferences.clipboardSeconds)
                default: Clipboard.copy(password, clearAfter: Preferences.clipboardSeconds)
                }
                return ["ok": true]
            }
            // Como Bitwarden: tras rellenar, el código 2FA queda copiado para pegarlo en el paso siguiente.
            var reply: [String: Any] = ["user": user, "password": password]
            if let totp = TOTP.from(entry) {
                Clipboard.copy(totp.code(), clearAfter: Preferences.clipboardSeconds)
                reply["totpCopied"] = true
            }
            return reply
        default:
            return ["error": "bad-request"]
        }
    }

    private func pair(_ client: String, browser: String) async -> [String: Any] {
        if Self.paired.names[client] != nil { return ["paired": true] }
        guard !pairing.contains(client) else { return ["error": "pending"] }
        pairing.insert(client)
        defer { pairing.remove(client) }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = L("¿Conectar \(browser) con Hush?")
        alert.informativeText = L("Podrá rellenar tus contraseñas en las webs que visites. Comprueba que la extensión muestra el código \(Self.code(for: client)). Si no has pedido esto, pulsa «No conectar».")
        alert.addButton(withTitle: L("Conectar"))
        alert.addButton(withTitle: L("No conectar"))
        guard alert.runModal() == .alertFirstButtonReturn else { return ["error": "denied"] }
        Self.paired.add(client, name: browser)
        return ["paired": true]
    }

    private func entries(in model: AppModel, annotate: (Vault, KDBX.Entry) -> [String: Any] = { _, _ in [:] },
                         where include: (Vault, KDBX.Entry) -> Bool) -> [[String: Any]] {
        let recent = AppModel.recentEntryKeys
        var found: [(rank: Int, title: String, item: [String: Any])] = []
        for vault in model.openVaults {
            for (entry, folder) in Self.entriesWithFolder(vault.root, excluding: vault.excludedFromBrowsing) where entry.kind == .login && include(vault, entry) {
                let rank = recent.firstIndex(of: AppModel.recentKey(entry.uuid, in: vault.url)) ?? Int.max
                found.append((rank, entry.title, [
                    "uuid": entry.uuid.uuidString, "vault": vault.url.path, "vaultName": vault.name,
                    "title": entry.title.isEmpty ? L("Sin título") : entry.title, "user": vault.resolve(entry.userName),
                    "url": vault.resolve(entry.url), "totp": TOTP.from(entry) != nil, "folder": folder,
                    "fields": entry.customFields.map(\.key),
                ].merging(annotate(vault, entry)) { $1 }))
            }
        }
        // Primero las que has usado hace poco; luego por nombre.
        return found.sorted { a, b in
            a.rank != b.rank ? a.rank < b.rank : a.title.localizedStandardCompare(b.title) == .orderedAscending
        }.map(\.item)
    }

    // MARK: Relleno pedido por un agente

    var agentTabs = AgentTabs()

    private struct PendingRequest {
        let destination: AgentTabs.Destination
        let continuation: CheckedContinuation<[String: Any], Never>
    }
    private var requests: [String: PendingRequest] = [:]

    /// Una sola conexión, incluso si hay dos perfiles del mismo navegador. Nunca
    /// reenviar la petición tras una desconexión: los números de pestaña se reutilizan.
    func request(_ payload: [String: Any], at destination: AgentTabs.Destination) async -> [String: Any] {
        guard Self.paired.names[destination.client] != nil, let browser = BridgeConnection.find(destination.connection)
        else { return ["error": "tab-unavailable"] }
        let request = UUID().uuidString
        return await withCheckedContinuation { continuation in
            requests[request] = PendingRequest(destination: destination, continuation: continuation)
            var message = payload
            message["request"] = request
            message["tabId"] = destination.tabID
            browser.push(message)
            Task {
                try? await Task.sleep(for: .seconds(15))
                self.requests.removeValue(forKey: request)?.continuation.resume(returning: ["error": "timeout"])
            }
        }
    }

    /// Tarjetas o identidades de las bases abiertas, las usadas hace poco primero.
    private func formEntries(_ kind: EntryKind, in model: AppModel) -> [[String: Any]] {
        let recent = AppModel.recentEntryKeys
        var found: [(rank: Int, title: String, item: [String: Any])] = []
        for vault in model.openVaults {
            let resolve: (String) -> String = { vault.resolve($0) }
            for (entry, _) in Self.entriesWithFolder(vault.root, excluding: vault.excludedFromBrowsing) where entry.kind == kind {
                let rank = recent.firstIndex(of: AppModel.recentKey(entry.uuid, in: vault.url)) ?? Int.max
                let title = entry.title.isEmpty ? L("Sin título") : entry.title
                var item: [String: Any] = ["uuid": entry.uuid.uuidString, "vault": vault.url.path, "vaultName": vault.name, "title": title]
                if kind == .card {
                    let summary = FormFill.cardSummary(entry, resolve: resolve)
                    item["last4"] = summary.last4
                    item["brand"] = summary.brand?.rawValue ?? ""
                    item["brandName"] = summary.brand?.name ?? ""
                } else {
                    item["name"] = FormFill.fullName(entry, resolve: resolve)
                    item["subtitle"] = entry.identitySubtitle(resolve: resolve)
                }
                found.append((rank, title, item))
            }
        }
        return found.sorted { a, b in
            a.rank != b.rank ? a.rank < b.rank : a.title.localizedStandardCompare(b.title) == .orderedAscending
        }.map(\.item)
    }

    /// Como `allEntries`, con la carpeta de cada entrada («Correo/Trabajo»; vacía en la raíz).
    private static func entriesWithFolder(_ group: KDBX.Group, excluding excluded: Set<UUID>, path: [String] = []) -> [(KDBX.Entry, String)] {
        guard !excluded.contains(group.uuid) else { return [] }
        let folder = path.joined(separator: "/")
        return group.entries.map { ($0, folder) }
            + group.groups.flatMap { entriesWithFolder($0, excluding: excluded, path: path + [$0.displayName]) }
    }

    private func locate(_ message: [String: Any], in model: AppModel, kind: EntryKind = .login) -> (Vault, KDBX.Entry)? {
        guard let text = message["uuid"] as? String, let id = UUID(uuidString: text), let path = message["vault"] as? String,
              let vault = model.openVaults.first(where: { $0.url.path == path }),
              let entry = vault.locate(id)?.entry, entry.kind == kind, !vault.isInRecycleBin(id) else { return nil }
        return (vault, entry)
    }
}

/// Una conexión del puente: mensajes con 4 bytes de longitud delante, igual que la mensajería nativa.
private final class BridgeConnection: @unchecked Sendable {
    private let fd: Int32
    private let writeQueue = DispatchQueue(label: "hush.bridge.write")
    private var browser = L("El navegador")
    /// Se marca (en la cola de escritura) al cerrar, para no escribir en un descriptor ya cerrado.
    private var closed = false
    private let connection = UUID()
    private static let lock = NSLock()
    nonisolated(unsafe) private static var open: [UUID: BridgeConnection] = [:]

    static func find(_ id: UUID) -> BridgeConnection? {
        lock.withLock { open[id] }
    }

    /// Mensaje de Hush a la extensión sin que ella lo haya pedido (lleva `push`, no `id`).
    func push(_ message: [String: Any]) { send(message) }

    init(fd: Int32) {
        self.fd = fd
        // Si el puente se va mientras respondemos, que falle la escritura en vez de cerrar la app (SIGPIPE).
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    func start() {
        Self.lock.withLock { Self.open[connection] = self }
        Thread.detachNewThread { [self] in
            while let message = readMessage() {
                if message["type"] as? String == "_bridge" {
                    if let name = message["browser"] as? String, !name.isEmpty { browser = name }
                    continue
                }
                if message["type"] as? String == "_reconnect" { continue }
                let id = message["id"]
                let browser = browser
                Task { @MainActor in
                    var reply = await BrowserBridge.shared.handle(message, browser: browser, connection: self.connection)
                    reply["id"] = id
                    self.send(reply)
                }
            }
            Self.lock.withLock { _ = Self.open.removeValue(forKey: connection) }
            writeQueue.sync { closed = true; close(fd) }
        }
    }

    private func readExactly(_ count: Int) -> Data? {
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            let n = data.withUnsafeMutableBytes { read(fd, $0.baseAddress! + offset, count - offset) }
            if n <= 0 { return nil }
            offset += n
        }
        return data
    }

    private func readMessage() -> [String: Any]? {
        guard let header = readExactly(4) else { return nil }
        let length = Int(header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian })
        guard length > 0, length < 1_048_576, let body = readExactly(length) else { return nil }
        return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    }

    private func send(_ reply: [String: Any]) {
        guard let body = try? JSONSerialization.data(withJSONObject: reply) else { return }
        var length = UInt32(body.count).littleEndian
        var frame = Data(bytes: &length, count: 4)
        frame.append(body)
        writeQueue.async { [self] in
            guard !closed else { return }
            frame.withUnsafeBytes { buffer in
                var offset = 0
                while offset < buffer.count {
                    let n = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                    if n <= 0 { return }
                    offset += n
                }
            }
        }
    }
}
