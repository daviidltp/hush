import AppKit
import BovedaCore
import Darwin
import KDBXKit
import LocalAuthentication
import Security

/// Acceso de los agentes (Claude Code, Codex…) a las contraseñas, por el servidor MCP `hush-agent`.
///
/// Seguridad:
/// - Apagado hasta que lo enciendes en Ajustes → Agentes.
/// - El socket solo lo puede abrir tu usuario (0600) y la app solo acepta al `hush-agent` que va dentro de Hush.
/// - Cada agente (el programa que arranca `hush-agent`: claude, codex…) se aprueba una vez con Touch ID o la
///   contraseña del Mac, viendo qué pide y para qué. Un botón no basta: un agente que maneja apps podría pulsarlo él mismo.
/// - Nunca da lo privado (entradas o grupos marcados) ni la papelera.
/// - De una tarjeta solo dice el título, la marca y las cuatro últimas cifras. Se puede rellenar en un formulario de pago
///   (`cardFill`), con Touch ID en cada uso aunque el agente tenga el uso automático. El PIN no se usa nunca.
/// - No desbloquea solo ni alarga el bloqueo automático: si Hush se bloquea, los agentes dejan de leer.
/// - Uso automático solo con permiso explícito por agente. Las entradas marcadas siempre piden confirmación.
/// - Pueden crear entradas (hush_save, en el grupo «Agentes»), cambiarlas (hush_update) y mandarlas a la papelera
///   (hush_delete) sin ver lo secreto: lo secreto y los adjuntos los lee Hush de archivos. Cada escritura pide Touch ID
///   aparte, nunca se elimina nada del todo y cada cambio deja la versión anterior en el historial.
/// - Cada lectura queda apuntada (sin la contraseña) en Ajustes → Agentes.
@MainActor
final class AgentBridge {
    static let shared = AgentBridge()

    static var socketURL: URL { BrowserBridge.supportFolder.appending(path: "\(Bundle.main.bundleIdentifier ?? "hush").agents.sock") }
    static var agentURL: URL { Bundle.main.bundleURL.appending(path: "Contents/MacOS/hush-agent") }
    static let changed = Notification.Name("HushAgentsChanged")

    private var acceptSource: DispatchSourceRead?
    private var approving: Set<String> = []
    /// Agentes a los que dijiste que no en esta sesión: no se vuelve a preguntar hasta reiniciar Hush.
    private var denied: Set<String> = []
    private var unlocking = false
    /// Usos aprobados: «agente|entrada|campo» → hasta cuándo vale (10 minutos).
    private var grants: [String: Date] = [:]
    private var confirming: Set<String> = []
    /// Agentes con un Touch ID de escritura abierto (uno cada vez).
    private var writing: Set<String> = []
    static let grantLifetime: TimeInterval = 600

    // MARK: Arranque

    func start() {
        let path = Self.socketURL.path
        try? FileManager.default.createDirectory(at: BrowserBridge.supportFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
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
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .userInitiated))
        source.setEventHandler {
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            guard let agent = Self.identifyPeer(client) else { close(client); return }
            AgentConnection(fd: client, agent: agent).start()
        }
        source.resume()
        acceptSource = source
    }

    // MARK: Quién llama

    /// El programa que ha arrancado `hush-agent`. La clave es su firma (equipo + identificador) si está firmado,
    /// para que la aprobación sobreviva a las actualizaciones; si no, su ruta.
    struct Agent: Sendable {
        let key: String
        let name: String
        let path: String
    }

    /// Solo se acepta al `hush-agent` de esta misma app, ejecutado por tu usuario. Devuelve quién lo ha arrancado.
    nonisolated private static func identifyPeer(_ fd: Int32) -> Agent? {
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { return nil }
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0, let peer = executable(of: pid) else { return nil }
        let ours = Bundle.main.bundleURL.appending(path: "Contents/MacOS/hush-agent").resolvingSymlinksInPath().path
        guard URL(fileURLWithPath: peer).resolvingSymlinksInPath().path == ours else { return nil }
        // Si lo arranca una shell (sh -c …, env, npx), el agente es quien está por encima.
        var parent = parentPID(of: pid)
        for _ in 0..<6 {
            guard parent > 1, let path = executable(of: parent) else { return nil }
            let name = URL(fileURLWithPath: path).lastPathComponent
            if !launchers.contains(name) { return agent(pid: parent, path: path) }
            parent = parentPID(of: parent)
        }
        return nil
    }

    nonisolated private static let launchers: Set<String> = ["sh", "bash", "zsh", "dash", "fish", "env", "login", "sudo", "npx", "uvx", "timeout"]

    nonisolated private static func executable(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    nonisolated private static func parentPID(of pid: pid_t) -> pid_t {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return 0 }
        return pid_t(info.pbi_ppid)
    }

    /// Nombre corto para el aviso de Touch ID y los Ajustes: «Claude Code», no «2.1.337» (así se llama su ejecutable).
    nonisolated static func displayName(key: String, path: String) -> String {
        let known = ["com.anthropic.claude-code": "Claude Code", "codex": "Codex", "com.openai.codex": "Codex"]
        if let identifier = key.split(separator: "/").last.map(String.init), let name = known[identifier] { return name }
        let components = path.split(separator: "/").map(String.init)
        if let app = components.last(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
        // Si el ejecutable es solo un número de versión (…/claude/versions/2.1.337), vale más la carpeta del programa.
        let named = components.reversed().first { !($0.first?.isNumber ?? true) && $0 != "versions" && $0 != "bin" }
        return named ?? URL(fileURLWithPath: path).lastPathComponent
    }

    nonisolated private static func agent(pid: pid_t, path: String) -> Agent {
        var key = "path:" + path
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        if SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess, let code,
           SecCodeCheckValidity(code, [], nil) == errSecSuccess,
           SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
           SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
           let dict = info as? [String: Any],
           let team = dict[kSecCodeInfoTeamIdentifier as String] as? String,
           let identifier = dict[kSecCodeInfoIdentifier as String] as? String {
            key = "team:\(team)/\(identifier)"
        }
        // El nombre sale en los avisos y, sin firma, es el de una carpeta que pudo crear cualquiera.
        let name = AgentAccess.promptText(displayName(key: key, path: path), limit: 60) ?? "?"
        return Agent(key: key, name: name, path: path)
    }

    // MARK: Agentes aprobados y registro

    private static let approvedKey = "agentClients"
    private static let logKey = "agentLog"

    /// Agentes aprobados: clave → nombre.
    static var approved: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: approvedKey) as? [String: String] ?? [:] }
        set {
            for key in approved.keys where newValue[key] == nil {
                AgentPermission.revoke(key)
                shared.grants.removeAll()
            }
            UserDefaults.standard.set(newValue, forKey: approvedKey)
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    struct LogItem: Identifiable {
        let id = UUID()
        let date: Date
        let agent: String
        let title: String
        let vault: String
    }

    /// Últimas lecturas (las 100 más recientes primero). Solo el nombre de la entrada, nunca la contraseña.
    static var log: [LogItem] {
        (UserDefaults.standard.array(forKey: logKey) as? [[String: Any]] ?? []).compactMap { item in
            guard let date = item["date"] as? Date else { return nil }
            return LogItem(date: date, agent: item["agent"] as? String ?? "", title: item["title"] as? String ?? "", vault: item["vault"] as? String ?? "")
        }
    }

    static func clearLog() {
        UserDefaults.standard.removeObject(forKey: logKey)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    private static func record(_ agent: Agent, title: String, vault: String) {
        var items = UserDefaults.standard.array(forKey: logKey) as? [[String: Any]] ?? []
        items.insert(["date": Date(), "agent": agent.name, "title": AgentAccess.safeTitle(title), "vault": vault], at: 0)
        UserDefaults.standard.set(Array(items.prefix(100)), forKey: logKey)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    // MARK: Peticiones

    func handle(_ message: [String: Any], from agent: Agent) async -> [String: Any] {
        // `hush-agent` lo manda mientras espera otra respuesta, para saber si Hush sigue viva.
        if message["type"] as? String == "ping" { return ["alive": true] }
        guard Preferences.agentsEnabled else { return ["error": "disabled"] }
        if Self.approved[agent.key] == nil {
            guard !denied.contains(agent.key) else { return ["error": "denied"] }
            guard !approving.contains(agent.key) else { return ["error": "pending"] }
            approving.insert(agent.key)
            let answer = await approve(agent, message: message)
            approving.remove(agent.key)
            switch answer {
            case .allowed: break
            case .denied: denied.insert(agent.key); return ["error": "denied"]
            case .noAnswer: return ["error": "unanswered"]
            }
            Self.approved[agent.key] = agent.name
        }
        guard let model = AppModel.shared else { return ["error": "offline"] }
        let purpose = Self.purpose(message)

        if message["type"] as? String == "unlock" {
            if !model.openVaults.isEmpty { return ["unlocked": true] }
            guard !unlocking else { return ["error": "pending"] }
            unlocking = true
            defer { unlocking = false }
            return ["unlocked": await model.unlockFromMenuBar(for: agent.name, purpose: purpose)]
        }
        guard !model.openVaults.isEmpty else { return ["error": "locked"] }

        switch message["type"] as? String {
        case "search":
            let page = (message["url"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let terms = (message["query"] as? String ?? "").lowercased().split(separator: " ").map(String.init)
            var found: [[String: Any]] = []
            for vault in model.openVaults {
                let view = vault.agentView
                for entry in view.agentEntries {
                    // Una tarjeta no es de ninguna web: solo sale al buscar por nombre o al listar todo.
                    if !page.isEmpty, entry.kind == .card || !BrowserMatch.matches(page: page, entry: entry, resolve: { view.resolve($0) }) { continue }
                    var item = view.agentSummary(entry)
                    let text = [item["title"] as? String, item["username"] as? String, item["url"] as? String, item["group"] as? String, item["brand"] as? String, item["last4"] as? String]
                        .compactMap { $0 }.joined(separator: " ").lowercased()
                    guard terms.allSatisfy(text.contains) else { continue }
                    if model.openVaults.count > 1 { item["vault"] = vault.name }
                    found.append(item)
                }
            }
            found.sort { ($0["title"] as? String ?? "").localizedStandardCompare($1["title"] as? String ?? "") == .orderedAscending }
            return ["entries": Array(found.prefix(100)), "count": found.count]
        case "get":
            guard let text = message["id"] as? String, let id = UUID(uuidString: text) else { return ["error": "not-found"] }
            for vault in model.openVaults where vault.isVisibleToAgents(id) {
                let view = vault.agentView
                guard let entry = view.locate(id)?.entry else { continue }
                Self.record(agent, title: entry.title, vault: vault.name)
                return view.agentDetail(entry)
            }
            return ["error": "not-found"]
        case "prepare-fill", "fill":
            guard let text = message["id"] as? String, let id = UUID(uuidString: text) else { return ["error": "not-found"] }
            for vault in model.openVaults where vault.isVisibleToAgents(id) {
                guard let entry = vault.locate(id)?.entry else { continue }
                if entry.kind == .card {
                    guard let tab = message["tab"] as? String, !tab.isEmpty else { return ["error": "card-needs-tab"] }
                    return await cardFill(entry, in: vault, tab: tab, agent: agent, purpose: purpose)
                }
                guard entry.kind == .login else { return ["error": "not-login"] }
                if message["type"] as? String == "prepare-fill" {
                    let token = BrowserBridge.shared.agentTabs.reserve(agent: agent.key, vault: vault.url, entry: id)
                    return ["filled": false, "tab": "hush:\(token)", "open": "about:blank#hush-\(token)",
                            "next": "Open the returned URL in a NEW regular background tab with the Hush extension (omit isolatedContext). Navigate that same tab to the login form. Within 5 minutes call hush_fill with the same id and the returned hush: tab, not a browser page number."]
                }
                guard let tab = message["tab"] as? String, !tab.isEmpty else { return ["error": "bad-tab"] }
                if tab.hasPrefix("hush:") {
                    return await extensionFill(entry, in: vault, tab: tab, agent: agent, purpose: purpose)
                }
                return await browseFill(entry, in: vault.agentView, tab: tab, browse: message["browse"] as? String, agent: agent, purpose: purpose)
            }
            return ["error": "not-found"]
        case "secret":
            guard let text = message["id"] as? String, let id = UUID(uuidString: text) else { return ["error": "not-found"] }
            let requested = (message["field"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "password"
            for vault in model.openVaults where vault.isVisibleToAgents(id) {
                let view = vault.agentView
                guard let entry = view.locate(id)?.entry else { continue }
                guard entry.kind != .card else { return ["error": "card-secret"] }
                let key = requested.lowercased() == "password" ? FieldKey.password : requested
                guard key == FieldKey.password || !AgentAccess.isInternalField(key),
                      entry.strings.contains(where: { $0.key == key }) else { return ["error": "unknown-field-\(requested)"] }
                let value = view.resolve(entry.string(key))
                guard !value.isEmpty else { return ["error": "empty"] }
                if let refused = await confirmUse(agent, entry: entry, vault: vault, field: key, purpose: purpose) { return refused }
                guard let path = Self.handOver(value, in: BrowserBridge.supportFolder.appending(path: "agent-secrets")) else { return ["error": "secret-failed"] }
                Self.record(agent, title: key == FieldKey.password ? entry.title : "\(entry.title) · \(key)", vault: vault.name)
                return ["path": path, "expires_in_seconds": Int(Self.handOverLifetime), "single_use": true]
            }
            return ["error": "not-found"]
        case "save": return await create(message, from: agent, model: model)
        case "update": return await update(message, from: agent, model: model)
        case "delete": return await delete(message, from: agent, model: model)
        default:
            return ["error": "bad-request"]
        }
    }

    // MARK: Para qué lo pide

    /// Final de cada aviso: el motivo que da el agente, siempre como cita suya porque Hush no puede comprobarlo.
    private static func purpose(_ message: [String: Any]) -> String {
        guard let reason = AgentAccess.promptText(message["reason"] as? String) else { return ". " + L("No ha dicho para qué") }
        return ". " + L("Motivo que da: «\(reason)»")
    }

    /// Qué pide un agente que aún no tiene permiso. Esto lo sabe Hush por la petición, no porque lo diga el agente.
    private func firstRequest(_ message: [String: Any]) -> String {
        switch message["type"] as? String {
        case "search":
            let query = AgentAccess.promptText(message["query"] as? String, limit: 60) ?? AgentAccess.promptText(message["url"] as? String, limit: 60)
            return query.map { L("Ahora quiere buscar «\($0)»") } ?? L("Ahora quiere ver la lista de tus cuentas")
        case "get": return requestedTitle(message).map { L("Ahora quiere leer «\($0)»") } ?? L("Ahora quiere leer una cuenta")
        case "fill" where requestedEntry(message)?.kind == .card:
            return L("Ahora quiere rellenar tu tarjeta «\(requestedTitle(message) ?? "")»")
        case "prepare-fill", "fill", "secret":
            return requestedTitle(message).map { L("Ahora quiere usar la contraseña de «\($0)»") } ?? L("Ahora quiere usar una contraseña")
        case "save": return L("Ahora quiere guardar una cuenta nueva")
        case "update": return requestedTitle(message).map { L("Ahora quiere cambiar «\($0)»") } ?? L("Ahora quiere cambiar una cuenta")
        case "delete": return requestedTitle(message).map { L("Ahora quiere borrar «\($0)»") } ?? L("Ahora quiere borrar una cuenta")
        case "unlock": return L("Ahora quiere que desbloquees Hush")
        default: return L("Ahora quiere ver la lista de tus cuentas")
        }
    }

    private func requestedTitle(_ message: [String: Any]) -> String? {
        requestedEntry(message).map { Self.promptTitle($0.title) }
    }

    private func requestedEntry(_ message: [String: Any]) -> KDBX.Entry? {
        guard let id = (message["id"] as? String).flatMap(UUID.init(uuidString:)) else { return nil }
        return AppModel.shared?.openVaults.first { $0.isVisibleToAgents(id) }?.locate(id)?.entry
    }

    /// Un título o el nombre de un campo en un aviso. También los puede haber escrito un agente (hush_save, hush_update).
    nonisolated private static func promptTitle(_ title: String) -> String {
        AgentAccess.promptText(AgentAccess.safeTitle(title), limit: 60) ?? L("Sin título")
    }

    // MARK: Crear, cambiar y borrar

    /// Grupo donde van las entradas que crean los agentes (se crea la primera vez).
    static var savedGroupName: String { L("Agentes") }

    /// Lo que un agente quiere poner en una entrada. Lo secreto (contraseña, campos protegidos) y los adjuntos nunca
    /// llegan en el mensaje: el agente da rutas de archivos y los lee Hush, así no pasan por la conversación.
    private struct Changes {
        var text: [String: String] = [:]      // campos estándar: título, usuario, web, notas
        var plain: [String: String] = [:]
        var secrets: [String: String] = [:]   // incluye la contraseña
        var attachments: [(String, Data)] = []
        var remove: [String] = []

        var isEmpty: Bool { text.isEmpty && plain.isEmpty && secrets.isEmpty && attachments.isEmpty && remove.isEmpty }

        /// Resumen para el aviso de Touch ID, p. ej. «Mac (contraseña, 1 archivo)».
        func describe(_ title: String) -> String {
            let title = AgentBridge.promptTitle(title)
            var parts: [String] = []
            if secrets[FieldKey.password] != nil { parts.append(L("contraseña")) }
            if attachments.count == 1 { parts.append(L("1 archivo")) } else if attachments.count > 1 { parts.append(L("\(attachments.count) archivos")) }
            return parts.isEmpty ? title : "\(title) (\(parts.joined(separator: ", ")))"
        }

        func apply(to entry: inout KDBX.Entry) {
            for (key, value) in text { entry.set(key, value) }
            for key in remove { entry.remove(key) }
            for (key, value) in plain { entry.set(key, value, protected: false) }
            for (key, value) in secrets { entry.set(key, value, protected: true) }
        }
    }

    private struct WriteFailure: Error { let code: String; init(_ code: String) { self.code = code } }

    /// Nombres en inglés para los campos de las tarjetas, que en el archivo van en español.
    private static let cardAliases = ["holder": CardField.holder, "number": CardField.number,
                                      "expiry": CardField.expiry, "expiration": CardField.expiry, "cvv": CardField.cvv, "pin": CardField.pin]

    /// Valida el mensaje y lee los archivos (fuera del hilo principal) antes de pedir nada al usuario.
    private func readChanges(_ message: [String: Any], kind: EntryKind) async -> Result<Changes, WriteFailure> {
        func fieldName(_ raw: String) throws(WriteFailure) -> String {
            let name = raw.trimmingCharacters(in: .whitespaces)
            let resolved = kind == .card ? Self.cardAliases[name.lowercased()] ?? name : name
            guard !resolved.isEmpty, resolved.count <= 200, !AgentAccess.isInternalField(resolved) else { throw WriteFailure("bad-field-\(raw)") }
            return resolved
        }
        var changes = Changes()
        var files: [(key: String, path: String)] = []
        var attachmentPaths: [String] = []
        do throws(WriteFailure) {
            for (key, field, limit) in [("title", FieldKey.title, 1024), ("username", FieldKey.userName, 1024), ("url", FieldKey.url, 4096), ("notes", FieldKey.notes, 65536)] {
                guard let value = message[key] as? String else { continue }
                changes.text[field] = String((key == "notes" ? value : value.trimmingCharacters(in: .whitespacesAndNewlines)).prefix(limit))
            }
            if changes.text[FieldKey.title]?.isEmpty == true { throw WriteFailure("missing-title") }
            for (key, value) in message["fields"] as? [String: Any] ?? [:] {
                guard let value = value as? String else { continue }
                changes.plain[try fieldName(key)] = String(value.prefix(65536))
            }
            if let path = message["password_file"] as? String, !path.isEmpty { files.append((FieldKey.password, path)) }
            for (key, value) in message["secret_fields"] as? [String: Any] ?? [:] {
                guard let path = value as? String, !path.isEmpty else { continue }
                files.append((try fieldName(key), path))
            }
            for key in message["remove_fields"] as? [Any] ?? [] {
                guard let key = key as? String else { continue }
                changes.remove.append(try fieldName(key))
            }
            attachmentPaths = (message["attachments"] as? [Any] ?? []).compactMap { $0 as? String }
            let keys = Array(changes.plain.keys) + files.map(\.key)
            guard Set(keys).count == keys.count, Set(keys).isDisjoint(with: changes.remove), attachmentPaths.count <= 20 else { throw WriteFailure("bad-request") }
        } catch { return .failure(error) }

        let read = await Task.detached(priority: .userInitiated) { () -> Result<([String: String], [(String, Data)]), WriteFailure> in
            do throws(WriteFailure) {
                var secrets: [String: String] = [:]
                for file in files {
                    let data = try Self.readFile(file.path, limit: 64 * 1024)
                    guard var value = String(data: data, encoding: .utf8) else { throw WriteFailure("not-text-\(file.path)") }
                    if value.hasSuffix("\r\n") { value.removeLast() } else if value.hasSuffix("\n") { value.removeLast() }
                    guard !value.isEmpty else { throw WriteFailure("empty-file-\(file.path)") }
                    secrets[file.key] = value
                }
                var attachments: [(String, Data)] = []
                for path in attachmentPaths {
                    attachments.append((URL(fileURLWithPath: path).lastPathComponent, try Self.readFile(path, limit: AppModel.attachmentLimit)))
                }
                return .success((secrets, attachments))
            } catch { return .failure(error) }
        }.value
        switch read {
        case let .success((secrets, attachments)):
            changes.secrets = secrets
            changes.attachments = attachments
            return .success(changes)
        case let .failure(failure): return .failure(failure)
        }
    }

    /// Lee un archivo normal (no carpetas, tuberías ni dispositivos) con un límite de tamaño.
    nonisolated private static func readFile(_ path: String, limit: Int) throws(WriteFailure) -> Data {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true
        else { throw WriteFailure("unreadable-\(path)") }
        guard (values.fileSize ?? 0) <= limit else { throw WriteFailure("too-big-\(path)") }
        guard let data = try? Data(contentsOf: url) else { throw WriteFailure("unreadable-\(path)") }
        return data
    }

    /// Touch ID para cada cambio, sin los 10 minutos de gracia de los usos: cada escritura se aprueba aparte.
    private func confirmWrite(_ agent: Agent, reason: String) async -> [String: Any]? {
        guard !writing.contains(agent.key) else { return ["error": "pending"] }
        writing.insert(agent.key)
        defer { writing.remove(agent.key) }
        switch await Self.authenticate(reason) {
        case .allowed: return nil
        case .denied: return ["error": "write-denied"]
        case .noAnswer: return ["error": "unanswered"]
        }
    }

    /// La entrada que un agente quiere cambiar o borrar: tiene que poder verla y estar en la base activa.
    private func writable(_ message: [String: Any], model: AppModel) -> Result<(Vault, KDBX.Entry), WriteFailure> {
        guard let text = message["id"] as? String, let id = UUID(uuidString: text) else { return .failure(WriteFailure("not-found")) }
        for vault in model.openVaults where vault.isVisibleToAgents(id) {
            guard let entry = vault.locate(id)?.entry else { continue }
            guard vault.url == model.vault?.url else { return .failure(WriteFailure("other-vault-\(vault.name)")) }
            return .success((vault, entry))
        }
        return .failure(WriteFailure("not-found"))
    }

    /// Crea una entrada nueva (inicio de sesión, nota, tarjeta…) en el grupo «Agentes» de la base activa.
    private func create(_ message: [String: Any], from agent: Agent, model: AppModel) async -> [String: Any] {
        guard let active = model.vault else { return ["error": "locked"] }
        let kindName = (message["kind"] as? String ?? "login").lowercased()
        guard let kind = EntryKind(rawValue: kindName) else { return ["error": "unknown-kind-\(kindName)"] }
        guard let title = (message["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return ["error": "missing-title"] }
        let changes: Changes
        switch await readChanges(message, kind: kind) {
        case let .success(value): changes = value
        case let .failure(failure): return ["error": failure.code]
        }
        // macOS lo muestra como «La app Hush está intentando <esto>».
        let reason = L("guardar «\(changes.describe(title))», que te pasa «\(agent.name)», en el grupo «\(Self.savedGroupName)»") + Self.purpose(message)
        if let refused = await confirmWrite(agent, reason: reason) { return refused }
        // Mientras esperaba el Touch ID se pudo bloquear o cambiar de base.
        guard model.vault?.url == active.url, !model.changingCredentials else { return ["error": "busy"] }

        var entry = KDBX.Entry.make(title: title)
        entry.setKind(kind)
        changes.apply(to: &entry)
        let id = entry.uuid
        model.mutate { vault in
            let group = vault.root.groups.first { $0.name == Self.savedGroupName }?.uuid
                ?? vault.addGroup(named: Self.savedGroupName, to: vault.root.uuid)
            vault.addEntry(entry, to: group)
            for (name, data) in changes.attachments { vault.addAttachment(named: name, data: data, to: id) }
        }
        guard model.vault?.locate(id) != nil else { return ["error": "busy"] }
        return await finish(agent, log: L("Creada: \(title)"), vault: active, model: model,
                            reply: ["id": id.uuidString, "kind": kind.rawValue, "group": Self.savedGroupName])
    }

    /// Cambia una entrada que el agente puede ver. La versión anterior queda en su historial.
    private func update(_ message: [String: Any], from agent: Agent, model: AppModel) async -> [String: Any] {
        let vault: Vault, entry: KDBX.Entry
        switch writable(message, model: model) {
        case let .success(found): (vault, entry) = found
        case let .failure(failure): return ["error": failure.code]
        }
        let changes: Changes
        switch await readChanges(message, kind: entry.kind) {
        case let .success(value): changes = value
        case let .failure(failure): return ["error": failure.code]
        }
        guard !changes.isEmpty else { return ["error": "nothing-to-change"] }
        let reason = L("cambiar «\(changes.describe(entry.title))» como te pide «\(agent.name)» (la versión anterior queda en el historial)") + Self.purpose(message)
        if let refused = await confirmWrite(agent, reason: reason) { return refused }
        guard model.vault?.url == vault.url, model.vault?.locate(entry.uuid) != nil, !model.changingCredentials else { return ["error": "busy"] }
        let id = entry.uuid
        let before = model.revision
        model.mutate { vault in
            vault.updateEntry(id) {
                changes.apply(to: &$0)
                // Una tarjeta de otra app se reconoce por su número: que al quitárselo no pase a dar el CVV como un campo más.
                if entry.kind == .card { $0.setKind(.card) }
            }
            for (name, data) in changes.attachments { vault.addAttachment(named: name, data: data, to: id) }
        }
        guard model.revision != before else { return ["error": "busy"] }
        return await finish(agent, log: L("Cambiada: \(entry.title)"), vault: vault, model: model, reply: ["id": id.uuidString, "updated": true])
    }

    /// Manda una entrada a la papelera (nunca la elimina del todo: siempre se puede recuperar).
    private func delete(_ message: [String: Any], from agent: Agent, model: AppModel) async -> [String: Any] {
        let vault: Vault, entry: KDBX.Entry
        switch writable(message, model: model) {
        case let .success(found): (vault, entry) = found
        case let .failure(failure): return ["error": failure.code]
        }
        guard vault.usesRecycleBin else { return ["error": "bin-disabled"] }
        if let refused = await confirmWrite(agent, reason: L("mover «\(Self.promptTitle(entry.title))» a la papelera como te pide «\(agent.name)»") + Self.purpose(message)) { return refused }
        guard model.vault?.url == vault.url, model.vault?.isVisibleToAgents(entry.uuid) == true, !model.changingCredentials else { return ["error": "busy"] }
        model.mutate { $0.deleteEntry(entry.uuid) }
        guard model.vault?.isInRecycleBin(entry.uuid) == true else { return ["error": "busy"] }
        return await finish(agent, log: L("A la papelera: \(entry.title)"), vault: vault, model: model,
                            reply: ["id": entry.uuid.uuidString, "moved_to_recycle_bin": true])
    }

    private func finish(_ agent: Agent, log: String, vault: Vault, model: AppModel, reply: [String: Any]) async -> [String: Any] {
        model.noteActivity()
        Self.record(agent, title: log, vault: vault.name)
        // Se espera a que esté escrito (y comprobado) en el archivo. Si falla, Hush avisa y lo pone a salvo como siempre.
        await model.flushSaves()
        return reply.merging(["vault": vault.name, "saved": !model.unsavedURLs.contains(vault.url)]) { $1 }
    }

    private func confirmUse(_ agent: Agent, entry: KDBX.Entry, vault: Vault, field: String, purpose: String) async -> [String: Any]? {
        let id = entry.uuid
        func available() -> Bool {
            Preferences.agentsEnabled && Self.approved[agent.key] != nil &&
                AppModel.shared?.openVaults.contains {
                    $0.url == vault.url && $0.isVisibleToAgents(id) &&
                    $0.locate(id)?.entry.requiresAgentConfirmation == entry.requiresAgentConfirmation
                } == true
        }
        guard available() else { return ["error": "not-found"] }
        let automatic = AgentPermission.automatic(agent.key)
        if !entry.needsAgentPrompt(automatic: automatic, field: field) { return nil }
        let cacheable = !entry.requiresAgentConfirmation && !automatic
        let grant = "\(agent.key)|\(vault.url)|\(id.uuidString)|\(field)"
        if cacheable, let until = grants[grant], until > Date() { return nil }
        guard !confirming.contains(grant) else { return ["error": "pending"] }
        confirming.insert(grant)
        defer { confirming.remove(grant) }
        var title = Self.promptTitle(entry.title)
        if field != FieldKey.password { title += " · " + Self.promptTitle(field) }
        // macOS lo muestra como «La app Hush está intentando <esto>»: quien pide es el agente y quien da, Hush.
        let reason = L("darle a «\(agent.name)» tu contraseña de «\(title)» para que la use sin verla") + purpose
        switch await Self.authenticate(reason) {
        case .allowed: break
        case .denied: return ["error": "use-denied"]
        case .noAnswer: return ["error": "unanswered"]
        }
        guard available() else { return ["error": "not-found"] }
        if cacheable { grants[grant] = Date().addingTimeInterval(Self.grantLifetime) }
        return nil
    }

    // MARK: Rellenar en una pestaña reservada con la extensión

    private func extensionFill(_ entry: KDBX.Entry, in vault: Vault, tab: String, agent: Agent, purpose: String) async -> [String: Any] {
        let bridge = BrowserBridge.shared
        func destination(minimumRemaining: Duration = .zero) -> AgentTabs.Destination? {
            bridge.agentTabs.destination(for: tab, agent: agent.key, vault: vault.url, entry: entry.uuid, minimumRemaining: minimumRemaining)
        }
        guard let target = destination() else { return ["error": "tab-unavailable"] }
        guard confirming.insert(tab).inserted else { return ["error": "pending"] }
        defer { confirming.remove(tab) }

        let probe = await bridge.request(["push": "agent-probe"], at: target)
        guard let frames = probe["frames"] as? [[String: Any]] else {
            if let error = probe["error"] as? String, ["timeout", "tab-unavailable"].contains(error) { return ["error": error] }
            return ["error": "no-page"]
        }
        // El permiso y los sitios permitidos pueden cambiar durante la espera.
        func choose(in view: Vault, login: KDBX.Entry) -> AgentTabs.Choice {
            let plan = AgentTabs.choose(frames) { origin in
                BrowserMatch.matches(page: origin, entry: login, related: Preferences.relatedSites, resolve: { view.resolve($0) })
            }
            if case let .fill(top, frame) = plan {
                for origin in [top.origin, frame.origin] {
                    guard let site = SaveLogin.siteKey(for: origin), !Preferences.disabledSites.contains(site)
                    else { return .refuse("site-disabled") }
                }
            }
            return plan
        }
        let initial = vault.agentView
        let plan = choose(in: initial, login: entry)
        if case let .refuse(code) = plan { return ["error": code] }
        guard destination(minimumRemaining: .seconds(15)) == target else { return ["error": "tab-unavailable"] }
        if let refused = await confirmUse(agent, entry: entry, vault: vault, field: FieldKey.password, purpose: purpose) { return refused }
        guard destination(minimumRemaining: .seconds(15)) == target,
              let open = AppModel.shared?.openVaults.first(where: { $0.url == vault.url }),
              open.isVisibleToAgents(entry.uuid) else { return ["error": "tab-unavailable"] }
        let view = open.agentView
        guard let login = view.locate(entry.uuid)?.entry, login.kind == .login,
              view.resolve(login.userName) == initial.resolve(entry.userName),
              view.resolve(login.string(FieldKey.password)) == initial.resolve(entry.string(FieldKey.password)),
              case let .fill(top, frame) = plan, choose(in: view, login: login) == plan else { return ["error": "changed"] }
        Self.record(agent, title: login.title, vault: vault.name)
        // Caduca antes de que el puente deje de esperar (15 s), incluso si se duerme la extensión.
        let deadline = Date().addingTimeInterval(10).timeIntervalSince1970 * 1000
        let result = await bridge.request(["push": "agent-write", "deadline": deadline, "top": top.target, "frame": frame.target,
                                           "user": view.resolve(login.userName), "password": view.resolve(login.string(FieldKey.password))], at: target)
        if let error = result["error"] as? String, ["changed", "timeout", "tab-unavailable", "site-disabled"].contains(error) { return ["error": error] }
        guard let names = result["filled"] as? [String] else { return ["error": "fill-failed"] }
        let filled = ["username", "password"].filter { names.contains($0) }
        guard !filled.isEmpty else { return ["error": "no-field"] }
        AppModel.shared?.noteActivity()
        AppModel.markUsed(entry.uuid, in: vault.url)
        return Self.loginReply(filled, page: frame.origin)
    }

    private static func loginReply(_ filled: [String], page: String) -> [String: Any] {
        var reply: [String: Any] = ["filled": filled, "site": BrowseFill.host(of: page)]
        if !filled.contains("password") {
            reply["next"] = "Only the username was filled. Continue to the password step, then call hush_fill again with the same tab."
        }
        return reply
    }

    // MARK: Rellenar en una pestaña de browse

    /// `hush_fill` con `tab`: Hush mira la pestaña (sin secretos), comprueba que ella y el marco del formulario son de una
    /// web de la entrada, pide Touch ID y rellena con `browse execute`. Al agente solo le llega qué campos se rellenaron.
    private func browseFill(_ entry: KDBX.Entry, in vault: Vault, tab: String, browse: String?, agent: Agent, purpose: String) async -> [String: Any] {
        guard BrowseFill.isValidTab(tab) else { return ["error": "bad-tab"] }
        guard let executable = BrowseRunner.locate(browse) else { return ["error": "no-browse"] }
        let related = Preferences.relatedSites
        let matches: (String) -> Bool = { BrowserMatch.matches(page: $0, entry: entry, related: related, resolve: { vault.resolve($0) }) }

        func look() async -> Result<(BrowseFill.Frame, String), Failure> {
            let output = await BrowseRunner.run(executable, tab: tab, script: BrowseFill.probeScript)
            guard let output else { return .failure(Failure(code: "no-browse")) }
            guard let result = BrowseFill.result(in: output) else { return .failure(Failure(code: "browse-\(BrowseFill.errorLine(in: output))")) }
            switch BrowseFill.choose(BrowseFill.frames(in: result), matches: matches) {
            case let .fill(frame, topOrigin): return .success((frame, topOrigin))
            case let .refuse(code): return .failure(Failure(code: code))
            }
        }

        // Primero se mira la pestaña: si no es la web de la cuenta, ni se pide Touch ID.
        var target: (BrowseFill.Frame, String)
        switch await look() {
        case let .success(found): target = found
        case let .failure(failure): return ["error": failure.code]
        }
        if let refused = await confirmUse(agent, entry: entry, vault: vault, field: FieldKey.password, purpose: purpose) { return refused }
        Self.record(agent, title: entry.title, vault: vault.name)

        // Mientras esperaba el Touch ID la página pudo cambiar (el paso de la contraseña de Apple): se vuelve a mirar una vez.
        for attempt in 0..<2 {
            if attempt > 0 {
                switch await look() {
                case let .success(found): target = found
                case let .failure(failure): return ["error": failure.code]
                }
            }
            let (frame, topOrigin) = target
            let script = BrowseFill.fillScript(frame: frame, topOrigin: topOrigin,
                                               user: vault.resolve(entry.userName), password: vault.resolve(entry.string(FieldKey.password)))
            // La salida de este paso nunca se reenvía: solo se lee el código que devuelve el script.
            guard let output = await BrowseRunner.run(executable, tab: tab, script: script),
                  let result = BrowseFill.result(in: output) else { return ["error": "fill-failed"] }
            if let filled = result["filled"] as? [String] {
                AppModel.shared?.noteActivity()
                AppModel.markUsed(entry.uuid, in: vault.url)
                return Self.loginReply(filled, page: frame.url)
            }
            let code = result["error"] as? String ?? "fill-failed"
            if code != "changed" { return ["error": code == "no-field" ? "no-field" : "fill-failed"] }
        }
        return ["error": "changed"]
    }

    private struct Failure: Error { let code: String }

    // MARK: Rellenar una tarjeta

    /// forms.js, el de la extensión que va dentro de la app (y de su firma).
    private static let cardForms: String? = Bundle.main.resourceURL
        .flatMap { try? String(contentsOf: $0.appending(path: "Extension/chromium/forms.js"), encoding: .utf8) }

    /// `hush_fill` con una tarjeta (ver `CardFill`). Cada llamada pide Touch ID, enseñando la web y la tarjeta, y vale para
    /// un solo intento en ese sitio. `browse` se busca donde se instala: la ruta que sugiera el agente podría ser un
    /// programa suyo que se quedara con los datos.
    private func cardFill(_ entry: KDBX.Entry, in vault: Vault, tab: String, agent: Agent, purpose: String) async -> [String: Any] {
        guard BrowseFill.isValidTab(tab) else { return ["error": "bad-tab"] }
        guard let executable = BrowseRunner.locate(nil) else { return ["error": "no-browse"] }
        guard let forms = Self.cardForms else { return ["error": "fill-failed"] }
        let values: [String: String]
        switch CardFill.values(for: entry) {
        case let .ready(found): values = found
        case let .refuse(code): return ["error": code]
        }

        func look() async -> Result<CardFill.Plan, Failure> {
            guard let output = await BrowseRunner.run(executable, tab: tab, script: CardFill.probeScript(forms: forms)) else { return .failure(Failure(code: "no-browse")) }
            guard let result = BrowseFill.result(in: output) else { return .failure(Failure(code: "browse-\(BrowseFill.errorLine(in: output))")) }
            switch CardFill.choose(BrowseFill.frames(in: result)) {
            case let .fill(plan): return .success(plan)
            case let .refuse(code): return .failure(Failure(code: code))
            }
        }

        let approved: CardFill.Plan
        switch await look() {
        case let .success(plan): approved = plan
        case let .failure(failure): return ["error": failure.code]
        }

        // Un aviso de tarjeta cada vez, y sin los permisos de los demás usos (10 minutos, uso automático).
        guard !confirming.contains("card") else { return ["error": "pending"] }
        confirming.insert("card")
        defer { confirming.remove("card") }
        let site = CardFill.displaySite(of: approved.topOrigin), card = CardFill.displayCard(entry)
        // macOS lo muestra como «La app Hush está intentando <esto>». La web va primero, para que un título largo no la tape.
        let reason = approved.gateways.isEmpty
            ? L("rellenar en «\(site)» tu tarjeta «\(card)», que pide «\(agent.name)»")
            : L("rellenar en «\(site)», con el formulario de pago de «\(approved.gateways.joined(separator: ", "))», tu tarjeta «\(card)», que pide «\(agent.name)»")
        switch await Self.authenticate(reason + purpose) {
        case .allowed: break
        case .denied: return ["error": "card-denied"]
        case .noAnswer: return ["error": "unanswered"]
        }

        // Mientras esperaba, la tarjeta se pudo ocultar o cambiar, y la pestaña irse a otra web.
        func available() -> Bool {
            guard Preferences.agentsEnabled, Self.approved[agent.key] != nil,
                  let open = AppModel.shared?.openVaults.first(where: { $0.url == vault.url }), open.isVisibleToAgents(entry.uuid),
                  let current = open.locate(entry.uuid)?.entry else { return false }
            return CardFill.values(for: current) == .ready(values)
        }
        let plan: CardFill.Plan
        switch await look() {
        case let .success(found): plan = found
        case let .failure(failure): return ["error": failure.code]
        }
        guard plan.sameDestination(as: approved) else { return ["error": "card-changed"] }
        guard available() else { return ["error": "not-found"] }
        Self.record(agent, title: L("\(entry.title) en \(site)"), vault: vault.name)
        // La salida de este paso nunca se reenvía: solo se lee qué campos conocidos se han rellenado.
        guard let output = await BrowseRunner.run(executable, tab: tab, script: CardFill.fillScript(plan, values: values, forms: forms)),
              let result = BrowseFill.result(in: output) else { return ["error": "card-failed"] }
        let filled = CardFill.filled(in: result)
        guard !filled.isEmpty else { return ["error": result["error"] as? String == "changed" ? "card-changed" : "card-failed"] }
        AppModel.shared?.noteActivity()
        AppModel.markUsed(entry.uuid, in: vault.url)
        var reply: [String: Any] = ["filled": filled, "site": site, "next": "Hush does not submit the payment. Do not read the card fields back."]
        if !["number", "expiry", "cvv"].allSatisfy(filled.contains) {
            reply["note"] = "Not every card field was filled: either the form does not show it yet or the card lacks it in Hush."
        }
        return reply
    }

    // MARK: Secretos de un solo uso

    nonisolated static let handOverLifetime: TimeInterval = 120

    /// Deja el secreto en una tubería con nombre (FIFO) que solo puede abrir tu usuario. El agente la usa dentro de una
    /// orden («$(cat ruta)»), así que la contraseña llega al programa sin pasar por la conversación. Se puede leer una sola
    /// vez: después (o a los dos minutos si nadie la lee) la tubería desaparece.
    nonisolated static func handOver(_ value: String, in folder: URL) -> String? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(folder.path, 0o700)
        let path = folder.appending(path: UUID().uuidString.lowercased()).path
        guard mkfifo(path, 0o600) == 0 else { return nil }
        let data = Array(value.utf8)
        Thread.detachNewThread {
            defer { unlink(path) }
            let deadline = Date().addingTimeInterval(handOverLifetime)
            // Sin lector, abrir para escribir sin bloquear falla (ENXIO): se espera a que alguien la abra.
            var fd: Int32 = -1
            while fd < 0 && Date() < deadline {
                fd = open(path, O_WRONLY | O_NONBLOCK)
                if fd < 0 { usleep(50_000) }
            }
            guard fd >= 0 else { return }
            unlink(path)  // Nadie más puede abrirla ya.
            _ = fcntl(fd, F_SETFL, 0)
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            data.withUnsafeBytes { buffer in
                var offset = 0
                while offset < buffer.count {
                    let n = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                    if n <= 0 { break }
                    offset += n
                }
            }
            close(fd)
        }
        return path
    }

    /// Permiso para un agente nuevo: con Touch ID o la contraseña del Mac (un agente no puede ponerla por ti).
    /// Enseña qué está pidiendo ahora, pero el permiso es para todo lo visible: el aviso dice las dos cosas.
    private func approve(_ agent: Agent, message: [String: Any]) async -> Answer {
        await Self.authenticate(L("dar a «\(agent.name)» acceso a tus cuentas") + ". " + firstRequest(message) + Self.purpose(message))
    }

    // MARK: Touch ID con límite

    private enum Answer { case allowed, denied, noAnswer }

    /// Lo que espera un Touch ID pedido por un agente. Si no estás delante, el aviso se cierra y el agente sigue con
    /// otra cosa, en vez de quedarse esperando (y dejar el aviso abierto) hasta que vuelvas.
    nonisolated static let answerLimit: TimeInterval = {
        #if DEBUG
        // Solo en la versión de pruebas: un límite corto para no esperar 3 minutos.
        if let seconds = ProcessInfo.processInfo.environment["HUSH_TEST_ANSWER_LIMIT"].flatMap(TimeInterval.init) { return seconds }
        #endif
        return 180
    }()

    private static func authenticate(_ reason: String) async -> Answer {
        NSApp.activate()
        let context = LAContext()
        var expired = false
        let limit = Task { @MainActor in
            try await Task.sleep(for: .seconds(answerLimit))
            expired = true
            context.invalidate()
        }
        defer { limit.cancel() }
        let ok = await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in continuation.resume(returning: ok) }
        }
        return ok ? .allowed : expired ? .noAnswer : .denied
    }
}

/// Una conexión de `hush-agent`: mensajes con 4 bytes de longitud delante, uno detrás de otro.
private final class AgentConnection: @unchecked Sendable {
    private let fd: Int32
    private let agent: AgentBridge.Agent

    init(fd: Int32, agent: AgentBridge.Agent) {
        self.fd = fd
        self.agent = agent
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    func start() {
        Thread.detachNewThread { [self] in
            // hush-agent espera cada respuesta antes de mandar otra pregunta: se atienden en orden.
            while let message = readMessage() {
                let semaphore = DispatchSemaphore(value: 0)
                var reply: [String: Any] = [:]
                let agent = agent
                Task { @MainActor in
                    // Si el agente ya se cansó de esperar y colgó, su petición no se atiende tarde.
                    if !self.peerHungUp { reply = await AgentBridge.shared.handle(message, from: agent) }
                    semaphore.signal()
                }
                semaphore.wait()
                guard send(reply) else { break }
            }
            close(fd)
        }
    }

    private var peerHungUp: Bool {
        var byte: UInt8 = 0
        return recv(fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT) == 0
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

    private func send(_ reply: [String: Any]) -> Bool {
        guard let body = try? JSONSerialization.data(withJSONObject: reply) else { return false }
        var length = UInt32(body.count).littleEndian
        var frame = Data(bytes: &length, count: 4)
        frame.append(body)
        return frame.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let n = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
    }
}

/// Lanza `browse execute` para `hush_fill`. El script va por la entrada estándar (`--file -`): lo que lleva (la
/// contraseña, al rellenar) no sale en la lista de procesos ni toca el disco.
enum BrowseRunner {
    /// La ruta que encontró `hush-agent` en el PATH del agente o, si no, donde lo instala `browse install`.
    static func locate(_ suggested: String?) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [suggested, "\(home)/.local/bin/browse", "/opt/homebrew/bin/browse", "/usr/local/bin/browse"]
        return candidates.compactMap { $0 }.first { path in
            path.hasPrefix("/") && (path as NSString).lastPathComponent == "browse" && FileManager.default.isExecutableFile(atPath: path)
        }
    }

    /// Salida de `browse` (normal y de errores juntas), o nil si no se pudo lanzar. Se corta a los 40 segundos.
    static func run(_ executable: String, tab: String, script: String) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = ["execute", "--tab", tab, "--file", "-", "--timeoutMs", "30000"]
                let input = Pipe(), output = Pipe()
                process.standardInput = input
                process.standardOutput = output
                process.standardError = output
                do { try process.run() } catch { return continuation.resume(returning: nil) }
                let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 40, execute: stop)
                try? input.fileHandleForWriting.write(contentsOf: Data(script.utf8))
                try? input.fileHandleForWriting.close()
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                stop.cancel()
                continuation.resume(returning: String(decoding: data, as: UTF8.self))
            }
        }
    }
}
