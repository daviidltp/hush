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
///   contraseña del Mac. Un botón no basta: un agente que maneja apps podría pulsarlo él mismo.
/// - Nunca da lo privado (entradas o grupos marcados), la papelera ni las tarjetas.
/// - No desbloquea solo ni alarga el bloqueo automático: si Hush se bloquea, los agentes dejan de leer.
/// - Cada vez que un agente va a usar una contraseña o un campo protegido (hush_fill, hush_secret) te pide Touch ID,
///   con el nombre del agente y de la cuenta. Vale 10 minutos para ese agente y esa cuenta.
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
        return Agent(key: key, name: displayName(key: key, path: path), path: path)
    }

    // MARK: Agentes aprobados y registro

    private static let approvedKey = "agentClients"
    private static let logKey = "agentLog"

    /// Agentes aprobados: clave → nombre.
    static var approved: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: approvedKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: approvedKey); NotificationCenter.default.post(name: changed, object: nil) }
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
        items.insert(["date": Date(), "agent": agent.name, "title": title, "vault": vault], at: 0)
        UserDefaults.standard.set(Array(items.prefix(100)), forKey: logKey)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    // MARK: Peticiones

    func handle(_ message: [String: Any], from agent: Agent) async -> [String: Any] {
        guard Preferences.agentsEnabled else { return ["error": "disabled"] }
        if Self.approved[agent.key] == nil {
            guard !denied.contains(agent.key) else { return ["error": "denied"] }
            guard !approving.contains(agent.key) else { return ["error": "pending"] }
            approving.insert(agent.key)
            let allowed = await approve(agent)
            approving.remove(agent.key)
            guard allowed else { denied.insert(agent.key); return ["error": "denied"] }
            Self.approved[agent.key] = agent.name
        }
        guard let model = AppModel.shared else { return ["error": "offline"] }

        if message["type"] as? String == "unlock" {
            if !model.openVaults.isEmpty { return ["unlocked": true] }
            guard !unlocking else { return ["error": "pending"] }
            unlocking = true
            defer { unlocking = false }
            return ["unlocked": await model.unlockFromMenuBar()]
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
                    if !page.isEmpty, !BrowserMatch.matches(page: page, entry: entry, resolve: { view.resolve($0) }) { continue }
                    var item = view.agentSummary(entry)
                    let text = [entry.title, item["username"] as? String, item["url"] as? String, item["group"] as? String]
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
        case "fill":
            guard let text = message["id"] as? String, let id = UUID(uuidString: text) else { return ["error": "not-found"] }
            for vault in model.openVaults where vault.isVisibleToAgents(id) {
                guard let entry = vault.locate(id)?.entry else { continue }
                guard entry.kind == .login else { return ["error": "not-login"] }
                if let refused = await confirmUse(agent, id: id, field: FieldKey.password, title: entry.title) { return refused }
                Self.record(agent, title: entry.title, vault: vault.name)
                return await BrowserBridge.shared.agentFill(entry, in: vault)
            }
            return ["error": "not-found"]
        case "secret":
            guard let text = message["id"] as? String, let id = UUID(uuidString: text) else { return ["error": "not-found"] }
            let requested = (message["field"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "password"
            for vault in model.openVaults where vault.isVisibleToAgents(id) {
                let view = vault.agentView
                guard let entry = view.locate(id)?.entry else { continue }
                let key = requested.lowercased() == "password" ? FieldKey.password : requested
                guard key == FieldKey.password || !AgentAccess.isInternalField(key),
                      entry.strings.contains(where: { $0.key == key }) else { return ["error": "unknown-field-\(requested)"] }
                let value = view.resolve(entry.string(key))
                guard !value.isEmpty else { return ["error": "empty"] }
                let what = key == FieldKey.password ? entry.title : "\(entry.title) · \(key)"
                if let refused = await confirmUse(agent, id: id, field: key, title: what) { return refused }
                guard let path = Self.handOver(value, in: BrowserBridge.supportFolder.appending(path: "agent-secrets")) else { return ["error": "secret-failed"] }
                Self.record(agent, title: key == FieldKey.password ? entry.title : "\(entry.title) · \(key)", vault: vault.name)
                return ["path": path, "expires_in_seconds": Int(Self.handOverLifetime), "single_use": true]
            }
            return ["error": "not-found"]
        default:
            return ["error": "bad-request"]
        }
    }

    /// Pide Touch ID antes de que un agente use un secreto, salvo que ya lo aprobaras hace menos de 10 minutos.
    /// Devuelve el error para el agente si no se puede usar, o nil si sí.
    private func confirmUse(_ agent: Agent, id: UUID, field: String, title: String) async -> [String: Any]? {
        let grant = "\(agent.key)|\(id.uuidString)|\(field)"
        if let until = grants[grant], until > Date() { return nil }
        guard !confirming.contains(grant) else { return ["error": "pending"] }
        confirming.insert(grant)
        defer { confirming.remove(grant) }
        NSApp.activate()
        let context = LAContext()
        // macOS lo muestra como «La app Hush está intentando <esto>»: quien pide es el agente y quien da, Hush.
        let reason = L("darle a «\(agent.name)» tu contraseña de «\(title)» para que la use sin verla")
        let ok = await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in continuation.resume(returning: ok) }
        }
        guard ok else { return ["error": "use-denied"] }
        grants[grant] = Date().addingTimeInterval(Self.grantLifetime)
        return nil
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
    private func approve(_ agent: Agent) async -> Bool {
        NSApp.activate()
        let context = LAContext()
        let reason = L("dar a «\(agent.name)» acceso a tus cuentas")
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in continuation.resume(returning: ok) }
        }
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
                    reply = await AgentBridge.shared.handle(message, from: agent)
                    semaphore.signal()
                }
                semaphore.wait()
                guard send(reply) else { break }
            }
            close(fd)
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
