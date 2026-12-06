import Darwin
import Foundation

// Servidor MCP para que los agentes (Claude Code, Codex…) pidan contraseñas a Hush.
// El agente lo arranca y habla JSON-RPC por la entrada y salida estándar (una línea por mensaje).
// Aquí no se guarda ni se decide nada: cada petición pasa a la app por un socket local y es Hush quien
// comprueba qué agente la hace, pide permiso la primera vez y no da nada de lo marcado como privado.

let bundleID: String = {
    // Va dentro de Hush.app/Contents/MacOS: el identificador es el de la app que lo contiene.
    let app = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return Bundle(url: app)?.bundleIdentifier ?? "com.david.boveda"
}()
let socketPath = FileManager.default.homeDirectoryForCurrentUser
    .appending(path: "Library/Application Support/Hush/\(bundleID).agents.sock").path

// MARK: Socket con la app

func connectSocket() -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(socketPath.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { close(fd); return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { buffer in
        buffer.copyBytes(from: bytes)
        buffer[bytes.count] = 0
    }
    let size = socklen_t(MemoryLayout<sockaddr_un>.size)
    let result = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, size) } }
    if result == 0 {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }
    close(fd)
    return nil
}

/// Si Hush no está abierta, se abre en segundo plano y se espera un poco a que escuche.
func connectOrLaunch() -> Int32? {
    if let fd = connectSocket() { return fd }
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-g", "-b", bundleID]
    try? open.run()
    open.waitUntilExit()
    for _ in 0..<100 {
        usleep(100_000)
        if let fd = connectSocket() { return fd }
    }
    return nil
}

var connection: Int32?

func writeAll(_ fd: Int32, _ data: Data) -> Bool {
    data.withUnsafeBytes { buffer in
        var offset = 0
        while offset < buffer.count {
            let n = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
            if n <= 0 { return false }
            offset += n
        }
        return true
    }
}

func readExactly(_ fd: Int32, _ count: Int) -> Data? {
    var data = Data(count: count)
    var offset = 0
    while offset < count {
        let n = data.withUnsafeMutableBytes { read(fd, $0.baseAddress! + offset, count - offset) }
        if n <= 0 { return nil }
        offset += n
    }
    return data
}

/// Pregunta a la app. Si la conexión se había caído (Hush se cerró), se reintenta una vez.
func ask(_ request: [String: Any]) -> [String: Any] {
    guard let body = try? JSONSerialization.data(withJSONObject: request) else { return ["error": "bad-request"] }
    var length = UInt32(body.count).littleEndian
    var frame = Data(bytes: &length, count: 4)
    frame.append(body)
    for _ in 0..<2 {
        if connection == nil { connection = connectOrLaunch() }
        guard let fd = connection else { return ["error": "offline"] }
        if writeAll(fd, frame), let header = readExactly(fd, 4) {
            let size = Int(header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian })
            if size > 0, size < 16_777_216, let reply = readExactly(fd, size) {
                return (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any] ?? ["error": "bad-reply"]
            }
        }
        close(fd)
        connection = nil
    }
    return ["error": "offline"]
}

// MARK: Herramientas MCP

let tools: [[String: Any]] = [
    [
        "name": "hush_search",
        "description": "Search the user's Hush password manager. Returns matching entries (title, username, URL, group, custom field names, whether it has 2FA), never passwords. Pass `url` to get the logins for a website, `query` to search by name/username/URL, or nothing to list everything you can access.",
        "inputSchema": [
            "type": "object",
            "properties": [
                "query": ["type": "string", "description": "Words to look for in the title, username, URL or group."],
                "url": ["type": "string", "description": "Website address; returns the logins saved for that site."],
            ],
        ],
    ],
    [
        "name": "hush_get",
        "description": "Get one entry from Hush: username, URL, current 2FA code, notes and non-secret custom fields. Passwords and protected fields (API keys, PINs…) are never returned here; to use them, call hush_fill (website login) or hush_secret (anywhere else). Use the `id` from hush_search; every read is logged and shown to the user.",
        "inputSchema": [
            "type": "object",
            "properties": ["id": ["type": "string", "description": "Entry id from hush_search."]],
            "required": ["id"],
        ],
    ],
    [
        "name": "hush_fill",
        "description": "Log in on a website without seeing the password: Hush fills the username and password of this entry into the login form of an open browser tab for that site (the browser needs the Hush extension). First open the login page, then call this with the `id` from hush_search, then submit the form yourself. The user confirms with Touch ID first (valid 10 minutes per entry), so the call may wait for them. If the site then asks for a 2FA code, get it with hush_get.",
        "inputSchema": [
            "type": "object",
            "properties": ["id": ["type": "string", "description": "Entry id from hush_search."]],
            "required": ["id"],
        ],
    ],
    [
        "name": "hush_secret",
        "description": "Use a password (or a protected field such as an API key) without seeing it, anywhere: terminal, scripts, config, ssh, a browser you drive. Returns the path of a single-use pipe that holds the secret. Read it ONLY inside the command that needs it, e.g. `mysql -p\"$(cat PATH)\"`, `printf %s \"$(cat PATH)\" | gh auth login --with-token`, or `export STRIPE_KEY=\"$(cat PATH)\"` in the same command. Never print, echo, log or save its contents, and never read it on its own. It works once and expires after 2 minutes: call hush_secret again for each use. The user confirms each use with Touch ID (valid 10 minutes per entry), so the call may wait for them. For website logins in a browser with the Hush extension, prefer hush_fill.",
        "inputSchema": [
            "type": "object",
            "properties": [
                "id": ["type": "string", "description": "Entry id from hush_search."],
                "field": ["type": "string", "description": "Which secret: \"password\" (default) or the name of a field listed in hidden_fields by hush_get."],
            ],
            "required": ["id"],
        ],
    ],
    [
        "name": "hush_unlock",
        "description": "If Hush is locked, ask the user to unlock it (Touch ID prompt on their Mac). Returns once it is unlocked or the user cancels.",
        "inputSchema": ["type": "object", "properties": [String: Any]()],
    ],
]

/// Explicación para el agente de cada error que puede devolver la app.
func explain(_ error: String) -> String {
    switch error {
    case "offline": return "Hush is not running and could not be opened."
    case "disabled": return "Agent access is turned off in Hush (Settings → Agents). Ask the user to turn it on."
    case "denied": return "The user did not allow this agent to use Hush. Do not retry unless the user asks you to."
    case "pending": return "Hush is already asking the user for permission. Wait for them to answer and try again."
    case "locked": return "Hush is locked. Call hush_unlock to ask the user to unlock it, or ask them to do it."
    case "not-found": return "No entry with that id, or it is private (hidden from agents). Use hush_search to find what you can access."
    case "not-login": return "That entry is not a website login, so it cannot be filled."
    case "no-browser": return "No browser with the Hush extension is connected. Open or reload the login page in a browser that has the Hush extension, then call hush_fill again."
    case "no-page": return "No open tab is on a website saved in this entry. Open the site's login page first, then call hush_fill again."
    case "no-field": return "The site is open, but the page lacks a login field. Go to the login form (click \"Log in\" if needed), then call hush_fill again."
    case "use-denied": return "The user did not approve using this password. Do not retry unless the user asks you to."
    case "empty": return "That secret is empty in Hush."
    case "secret-failed": return "Hush could not hand over the secret. Try again."
    case let code where code.hasPrefix("unknown-field-"): return "This entry lacks a field named \"\(code.dropFirst(14))\". Use hush_get to see its hidden_fields."
    case "timeout": return "The browser did not answer in time. Reload the login page and call hush_fill again."
    case "insecure-page": return "The page is not encrypted (http), so Hush will not fill the password there."
    default: return "Hush answered: \(error)."
    }
}

func callTool(_ name: String, _ arguments: [String: Any]) -> (text: String, isError: Bool) {
    var request: [String: Any]
    switch name {
    case "hush_search": request = ["type": "search", "query": arguments["query"] as? String ?? "", "url": arguments["url"] as? String ?? ""]
    case "hush_get": request = ["type": "get", "id": arguments["id"] as? String ?? ""]
    case "hush_fill": request = ["type": "fill", "id": arguments["id"] as? String ?? ""]
    case "hush_secret": request = ["type": "secret", "id": arguments["id"] as? String ?? "", "field": arguments["field"] as? String ?? ""]
    case "hush_unlock": request = ["type": "unlock"]
    default: return ("Unknown tool \(name).", true)
    }
    let reply = ask(request)
    if let error = reply["error"] as? String { return (explain(error), true) }
    let data = (try? JSONSerialization.data(withJSONObject: reply, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
    return (String(decoding: data, as: UTF8.self), false)
}

// MARK: JSON-RPC por la entrada estándar

func send(_ message: [String: Any]) {
    guard var data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { return }
    data.append(0x0A)
    _ = writeAll(STDOUT_FILENO, data)
}

func handle(_ message: [String: Any]) {
    let method = message["method"] as? String ?? ""
    guard let id = message["id"] else { return }  // Notificaciones (como notifications/initialized): no se responden.
    let params = message["params"] as? [String: Any] ?? [:]
    switch method {
    case "initialize":
        let version = params["protocolVersion"] as? String ?? "2025-06-18"
        let info = Bundle(url: URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())?
            .infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"
        send(["jsonrpc": "2.0", "id": id, "result": [
            "protocolVersion": version,
            "capabilities": ["tools": [String: Any]()],
            "serverInfo": ["name": "hush", "version": info],
            "instructions": "Hush is the user's password manager. Use hush_search to find a login. To log in on a website, open its login page and call hush_fill: Hush types the username and password into the page, you never see the password. To use a password or API key anywhere else (terminal, scripts, ssh…), call hush_secret and read the pipe it returns only inside the command that needs it, never printing it. hush_get gives the username, current 2FA code and notes. Private entries are never returned.",
        ]])
    case "ping":
        send(["jsonrpc": "2.0", "id": id, "result": [String: Any]()])
    case "tools/list":
        send(["jsonrpc": "2.0", "id": id, "result": ["tools": tools]])
    case "tools/call":
        let result = callTool(params["name"] as? String ?? "", params["arguments"] as? [String: Any] ?? [:])
        send(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": result.text]], "isError": result.isError]])
    default:
        send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]])
    }
}

signal(SIGPIPE, SIG_IGN)
while let line = readLine(strippingNewline: true) {
    guard !line.isEmpty, let data = line.data(using: .utf8),
          let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
    handle(message)
}
