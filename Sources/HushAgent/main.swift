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
    try? open.run()  // Sin esperar a que termine: con Hush pausada podría no volver.
    for _ in 0..<100 {
        usleep(100_000)
        if let fd = connectSocket() { return fd }
    }
    return nil
}

/// Conexiones libres con la app. Cada llamada usa la suya, así una que espera tu Touch ID no para a las demás.
let idleLock = NSLock()
var idle: [Int32] = []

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

func frame(_ request: [String: Any]) -> Data? {
    guard let body = try? JSONSerialization.data(withJSONObject: request) else { return nil }
    var length = UInt32(body.count).littleEndian
    var frame = Data(bytes: &length, count: 4)
    frame.append(body)
    return frame
}

/// Espera a que haya algo que leer (o a que cuelguen). false si pasa el tiempo.
func readable(_ fd: Int32, within seconds: Int32) -> Bool {
    var item = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
    return poll(&item, 1, seconds * 1000) > 0
}

/// ¿Contesta Hush a algo que no necesita nada? Va por otra conexión: la de la petición está ocupada.
func isAlive() -> Bool {
    guard let fd = connectSocket() else { return false }
    defer { close(fd) }
    guard let ping = frame(["type": "ping"]), writeAll(fd, ping) else { return false }
    return readable(fd, within: 5)
}

/// Tope de cualquier petición. La app contesta antes: su Touch ID espera como mucho 3 minutos.
let longestWait: TimeInterval = 420

/// Espera la respuesta sin un límite corto (puede haber un Touch ID abierto), pero mirando si Hush sigue viva: si macOS
/// la ha pausado, el agente lo sabe en unos 20 segundos. Devuelve el error, o nil si ya hay respuesta.
func waitForReply(_ fd: Int32) -> String? {
    let start = ProcessInfo.processInfo.systemUptime
    var misses = 0
    while !readable(fd, within: 5) {
        if ProcessInfo.processInfo.systemUptime - start > longestWait { return "too-slow" }
        misses = isAlive() ? 0 : misses + 1
        // Pudo contestar justo mientras se comprobaba.
        if misses == 2 { return readable(fd, within: 0) ? nil : "frozen" }
    }
    return nil
}

/// Pregunta a la app. Si la conexión se había caído (Hush se cerró), se reintenta una vez con una nueva.
func ask(_ request: [String: Any]) -> [String: Any] {
    guard let message = frame(request) else { return ["error": "bad-request"] }
    for attempt in 0..<2 {
        let reused = attempt == 0 ? idleLock.withLock { idle.popLast() } : nil
        guard let fd = reused ?? connectOrLaunch() else { return ["error": "offline"] }
        // Si Hush se pausa a medias (o un mensaje largo no cabe en el socket), que leer y escribir tampoco esperen siempre.
        var limit = timeval(tv_sec: 20, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        if writeAll(fd, message) {
            if let error = waitForReply(fd) { close(fd); return ["error": error] }
            if let header = readExactly(fd, 4) {
                let size = Int(header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian })
                if size > 0, size < 16_777_216, let reply = readExactly(fd, size) {
                    idleLock.withLock { idle.append(fd) }
                    return (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any] ?? ["error": "bad-reply"]
                }
            }
        } else if errno == EAGAIN {
            close(fd)
            return ["error": "frozen"]
        }
        close(fd)
    }
    return ["error": "offline"]
}

/// `browse` del PATH del agente (o donde lo deja `browse install`): Hush lo usa para rellenar en la pestaña que le pasan.
func findBrowse() -> String? {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let folders = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init) + ["\(home)/.local/bin"]
    return folders.map { ($0 as NSString).expandingTildeInPath + "/browse" }
        .first { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }
}

// MARK: Herramientas MCP

/// Campos que comparten hush_save y hush_update.
let writeProperties: [String: Any] = [
    "title": ["type": "string", "description": "Entry name, e.g. \"App Store Connect API\"."],
    "username": ["type": "string", "description": "Username or email (not secret)."],
    "url": ["type": "string", "description": "Website or service URL."],
    "notes": ["type": "string", "description": "Notes (not secret), e.g. key id or issuer id. For a secure note with secret text, use secret_fields instead."],
    "password_file": ["type": "string", "description": "Path of a file whose contents are the password. A final newline is ignored."],
    "secret_fields": ["type": "object", "additionalProperties": ["type": "string"], "description": "Protected custom fields: field name → path of the file holding the value, e.g. {\"API key\": \"/path/to/file\"}."],
    "fields": ["type": "object", "additionalProperties": ["type": "string"], "description": "Non-secret custom fields: field name → value."],
    "attachments": ["type": "array", "items": ["type": "string"], "description": "Paths of files to attach as they are (e.g. AuthKey_ABC123.p8)."],
]

let baseTools: [[String: Any]] = [
    [
        "name": "hush_search",
        "description": "Search the user's Hush password manager. Returns matching entries (title, username, URL, group, custom field names, whether it has 2FA), never passwords. Payment cards show only title, brand and last 4 digits, and appear by name or when listing everything, not by `url`. Pass `url` to get the logins for a website, `query` to search by name/username/URL, or neither to list everything you can access.",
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
        "description": "Get one entry from Hush: username, URL, current 2FA code, notes and non-secret custom fields. Passwords and protected fields (API keys, PINs…) are never returned here; to use them, call hush_fill (website login) or hush_secret (anywhere else). For a payment card it returns only title, brand and last 4 digits. Use the `id` from hush_search; every read is logged and shown to the user.",
        "inputSchema": [
            "type": "object",
            "properties": ["id": ["type": "string", "description": "Entry id from hush_search."]],
            "required": ["id"],
        ],
    ],
    [
        "name": "hush_fill",
        "description": "Log in on a website without seeing the password, or fill a payment card in a checkout form without seeing it. LOGIN: with the Hush extension (including Helium), call with just id and reason to reserve a tab. Follow the returned instructions to open a regular tab and call again with the returned hush: tab. With browse, use the tab id from browse instead. With Ardia, open the page with `ardia browse` and pass the `tab-…` id from `ardia browse tab list` (t1, t2… do not work here); Hush finds the right Ardia by itself, also one with its own data folder, and leaves your session as it was. Hush types the username and password of this entry into the login form of that tab itself (also inside an iframe, such as Apple's sign-in), but only if the tab and the form's frame are on a website saved in the entry. Then submit the form yourself. If only the username was filled (sign-ins that ask for the email first), continue and call hush_fill again. Hush may ask the user for Touch ID depending on their agent and account settings, so the call may wait up to 3 minutes for them. If the site then asks for a 2FA code, get it with hush_get. CARD: open the checkout with browse or `ardia browse` until the card form is visible, then call this with the card's `id` and that `tab` (required). Hush fills number, expiry, CVV and cardholder name, also inside the payment provider's iframes (Stripe, Adyen, Redsys…), only on https pages and only in frames of that same site or a known payment provider. The user approves EVERY card fill with Touch ID, seeing the real website and which card it is; one approval is one attempt. The reply only says which fields were filled. Hush never presses Pay and never fills the PIN. Never read the card fields back from the page, and only fill a card for a purchase the user asked for.",
        "inputSchema": [
            "type": "object",
            "properties": [
                "id": ["type": "string", "description": "Entry id from hush_search."],
                "tab": ["type": "string", "description": "For extension logins omit this to reserve a new tab, then pass the returned hush: identifier. Otherwise pass the browse tab id (the `tab` that browse returned, e.g. \"1234\" or \"work-mail\") or the Ardia one (e.g. \"tab-myd5kmg35cb9-4\", from `ardia browse tab list`)."],
            ],
            "required": ["id"],
        ],
    ],
    [
        "name": "hush_secret",
        "description": "Use a password (or a protected field such as an API key) without seeing it, anywhere: terminal, scripts, config, ssh, a browser you drive. Returns the path of a single-use pipe that holds the secret. Read it ONLY inside the command that needs it, e.g. `mysql -p\"$(cat PATH)\"`, `printf %s \"$(cat PATH)\" | gh auth login --with-token`, or `export STRIPE_KEY=\"$(cat PATH)\"` in the same command. It does not work with payment cards: use hush_fill for those. Never print, echo, log or save its contents, and never read it on its own. It works once and expires after 2 minutes: call hush_secret again for each use. Hush may ask the user for Touch ID depending on their agent and account settings, so the call may wait up to 3 minutes for them. For website logins in a browser with the Hush extension, prefer hush_fill.",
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
        "name": "hush_save",
        "description": "Create a NEW entry in Hush (in its \"Agents\" group of the open vault) without seeing its secrets: a login, an API key, a secure note, a card, or a key/certificate file (.p8, .pem, .p12…). Secrets never go in the arguments: pass the PATH of a file that holds each one (for example the file from a secure secret prompt) and Hush reads it itself. Files to keep go in `attachments` by path (up to 20 MB each). The user confirms every save with Touch ID, so the call may wait up to 3 minutes for them. Once it returns an id you may delete the original files if the user wants them gone. Never print or read the secret files yourself.",
        "inputSchema": [
            "type": "object",
            "properties": writeProperties.merging([
                "kind": ["type": "string", "enum": ["login", "note", "card"], "description": "Entry type (default login). For a card use fields holder and expiry (MM/YY) and secret_fields number, cvv and pin. Afterwards agents can only see its title, brand and last 4 digits and fill it in a payment form with hush_fill (Touch ID every time); the PIN is only for the user."],
            ]) { $1 },
            "required": ["title"],
        ],
    ],
    [
        "name": "hush_update",
        "description": "Change an existing entry you can see (id from hush_search): any of title, username, url, notes, password, custom fields, add attachments or remove custom fields. Only the arguments you pass change. Secrets go as file paths, like in hush_save. Hush keeps the previous version in the entry's history, so the user can undo it. The user confirms every change with Touch ID.",
        "inputSchema": [
            "type": "object",
            "properties": writeProperties.merging([
                "id": ["type": "string", "description": "Entry id from hush_search."],
                "remove_fields": ["type": "array", "items": ["type": "string"], "description": "Names of custom fields to remove."],
            ]) { $1 },
            "required": ["id"],
        ],
    ],
    [
        "name": "hush_delete",
        "description": "Move an entry you can see to the recycle bin (id from hush_search). Nothing is ever deleted for good: the user can restore it from the recycle bin. The user confirms with Touch ID. Only do this when the user asked for it.",
        "inputSchema": [
            "type": "object",
            "properties": ["id": ["type": "string", "description": "Entry id from hush_search."]],
            "required": ["id"],
        ],
    ],
    [
        "name": "hush_unlock",
        "description": "If Hush is locked, ask the user to unlock it (Touch ID prompt on their Mac). Returns once it is unlocked or the user cancels.",
        "inputSchema": ["type": "object", "properties": [String: Any]()],
    ],
]

/// Motivo que Hush enseña en el aviso de Touch ID. Lo llevan todas: cualquiera puede ser la primera y pedir el permiso.
let reasonProperty: [String: Any] = [
    "type": "string",
    "description": "Why you need this, shown to the user in Hush's Touch ID prompt so they can decide. One short, specific sentence (under 160 characters) in the user's language saying what you will do with it, e.g. \"Deploy the shop website to Vercel, as you asked\". Be truthful, and never include secrets.",
]

let tools: [[String: Any]] = baseTools.map { tool in
    var tool = tool
    var schema = tool["inputSchema"] as? [String: Any] ?? [:]
    schema["properties"] = (schema["properties"] as? [String: Any] ?? [:]).merging(["reason": reasonProperty]) { $1 }
    schema["required"] = (schema["required"] as? [String] ?? []) + ["reason"]
    tool["inputSchema"] = schema
    return tool
}

/// Explicación para el agente de cada error que puede devolver la app.
func explain(_ error: String) -> String {
    switch error {
    case "offline": return "Hush is not running and could not be opened."
    case "frozen": return "Hush is open but not responding: macOS may have paused it because the Mac ran out of memory. Do not keep retrying. Ask the user to open Hush, or to force quit and reopen it if that does not wake it."
    case "unanswered": return "Nobody answered Hush's Touch ID prompt in 3 minutes, so Hush did nothing. The user is probably away: go on with other work and try again when they are back."
    case "too-slow": return "Hush took too long and the call was dropped. Check whether the change was made before trying again."
    case "disabled": return "Agent access is turned off in Hush (Settings → Agents). Ask the user to turn it on."
    case "denied": return "The user did not allow this agent to use Hush. Do not retry unless the user asks you to."
    case "pending": return "Hush is already asking the user for permission. Wait for them to answer and try again."
    case "locked": return "Hush is locked. Call hush_unlock to ask the user to unlock it, or ask them to do it."
    case "not-found": return "No entry with that id, or it is private (hidden from agents). Use hush_search to find what you can access."
    case "not-login": return "That entry is not a website login, so it cannot be filled."
    case "card-secret": return "Card details are never handed over. To pay on a website, open the checkout with browse or `ardia browse` and call hush_fill with this id and the `tab`."
    case "card-needs-tab": return "To fill a card, open the checkout with browse or `ardia browse` and call hush_fill with its `tab`."
    case "card-denied": return "The user did not approve filling this card. Nothing was filled. Do not retry unless the user asks you to."
    case "card-changed": return "The page changed while Hush was about to fill the card, so it stopped. Wait for the payment form to finish loading, then call hush_fill again (the user has to approve it again)."
    case "card-failed": return "Hush could not fill the card in that form. Do not retry in a loop: every attempt asks the user for Touch ID. Check that the card form is visible and tell the user if it fails again."
    case "card-reference": return "This card has references to other entries instead of its own data, so Hush will not fill it. Ask the user to write the details in the card."
    case "card-incomplete": return "This card lacks a valid number in Hush. Ask the user to complete it."
    case "card-field-missing": return "That tab lacks a visible card number field. Go to the step of the checkout with the card form (choose \"Card\" if needed), then call hush_fill again."
    case let code where code.hasPrefix("wrong-card-frame-"): return "The card form is in a frame from \(code.dropFirst(17)), which is neither this website nor a payment provider Hush knows, so it did not fill it. The user has to type the card there."
    case "no-browse": return "Hush could not find or run the browse command. Install browse in its usual place (~/.local/bin). For a login, omit tab to reserve a Hush extension tab. Never use a DevTools page number as a browse tab."
    case "missing-ardia": return "Hush could not run the `ardia` command. It only runs the one that Ardia itself installs and signs: reinstall it from Ardia (Settings → Plugins → Command Line)."
    case "bad-tab": return "Pass a tab from browse, a `tab-…` id from `ardia browse tab list` or the hush: tab from a reservation."
    case "tab-unavailable": return "The reserved tab is unavailable. Update or reload the Hush extension and check that it is paired and enabled in a regular browser context. Call hush_fill without tab to start again."
    case let code where code.hasPrefix("ardia-"): return "Ardia could not use that tab: \(code.dropFirst(6)). Nothing was filled. Check its `tab-…` id with `ardia browse tab list`; private windows do not work."
    case let code where code.hasPrefix("browse-"): return "browse could not use that tab: \(code.dropFirst(7)) Nothing was filled."
    case let code where code.hasPrefix("wrong-site-"): return "The tab is on \(code.dropFirst(11)), which is not a website saved in this entry, so Hush did not fill anything. Open the right login page in that tab or pick the right entry with hush_search."
    case let code where code.hasPrefix("wrong-frame-"): return "The login form is in a frame from \(code.dropFirst(12)), which is not a website saved in this entry, so Hush did not fill it."
    case "changed": return "The page changed while Hush was filling. Wait for the login page to finish loading, then call hush_fill again."
    case "fill-failed": return "Hush could not fill the form in that tab. Reload the login page and call hush_fill again."
    case "no-page": return "The selected tab is not ready. Check that the login page has loaded in that tab and try again."
    case "site-disabled": return "Hush is disabled on this site. Do not retry."
    case "no-field": return "The site is open, but the page lacks a login field. Go to the login form (click \"Log in\" if needed), then call hush_fill again."
    case "use-denied": return "The user did not approve using this password. Do not retry unless the user asks you to."
    case "empty": return "That secret is empty in Hush."
    case "secret-failed": return "Hush could not hand over the secret. Try again."
    case let code where code.hasPrefix("unknown-field-"): return "This entry lacks a field named \"\(code.dropFirst(14))\". Use hush_get to see its hidden_fields."
    case "write-denied": return "The user did not approve this change. Do not retry unless the user asks you to."
    case "nothing-to-change": return "Nothing to change: pass at least one field, file or attachment."
    case "bin-disabled": return "This vault has its recycle bin turned off, so Hush will not delete from it (it would be permanent). Ask the user to delete it themselves."
    case "bad-request": return "Invalid arguments (a field given twice, both set and removed, or more than 20 attachments)."
    case let code where code.hasPrefix("unknown-kind-"): return "Unknown kind \"\(code.dropFirst(13))\". Use login, note or card."
    case let code where code.hasPrefix("other-vault-"): return "That entry is in another open vault (\(code.dropFirst(12))). Ask the user to switch to it in Hush, then try again."
    case "missing-title": return "Give the entry a title."
    case let code where code.hasPrefix("bad-field-"): return "\"\(code.dropFirst(10))\" cannot be used as a custom field name (it is reserved or empty). Use title, username, url, notes and password_file for the standard fields."
    case let code where code.hasPrefix("unreadable-"): return "Hush could not read a regular file at \(code.dropFirst(11)). Check the path (use an absolute path)."
    case let code where code.hasPrefix("too-big-"): return "\(code.dropFirst(8)) is too big (secrets up to 64 KB, attachments up to 20 MB)."
    case let code where code.hasPrefix("not-text-"): return "\(code.dropFirst(9)) is not text. Pass binary files (keys, certificates) as attachments instead."
    case let code where code.hasPrefix("empty-file-"): return "\(code.dropFirst(11)) is empty."
    case "busy": return "Hush was busy (locked, switched vault or changing its master password) and did not save. Try again."
    case "timeout": return "The browser did not answer in time. Reload the login page and call hush_fill again."
    case "insecure-page": return "The page is not encrypted (http), so Hush will not fill anything there."
    default: return "Hush answered: \(error)."
    }
}

func callTool(_ name: String, _ arguments: [String: Any]) -> (text: String, isError: Bool) {
    var request: [String: Any]
    switch name {
    case "hush_search": request = ["type": "search", "query": arguments["query"] as? String ?? "", "url": arguments["url"] as? String ?? ""]
    case "hush_get": request = ["type": "get", "id": arguments["id"] as? String ?? ""]
    case "hush_fill":
        // Un tipo nuevo: una app antigua no debe interpretar la reserva como un relleno sin destino.
        request = ["type": "prepare-fill", "id": arguments["id"] as? String ?? ""]
        if let value = arguments["tab"], !(value is NSNull), value as? String != "" {
            // JSONSerialization también permite convertir true a 1.
            if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return (explain("bad-tab"), true) }
            guard let tab = (value as? String) ?? (value as? Int).map(String.init), !tab.isEmpty else { return (explain("bad-tab"), true) }
            request["type"] = "fill"
            request["tab"] = tab
            if !tab.hasPrefix("hush:"), let browse = findBrowse() { request["browse"] = browse }
        }
    case "hush_secret": request = ["type": "secret", "id": arguments["id"] as? String ?? "", "field": arguments["field"] as? String ?? ""]
    case "hush_save", "hush_update":
        // Las rutas relativas son de la carpeta del agente, no de la app.
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        func absolute(_ path: String) -> String {
            let expanded = (path as NSString).expandingTildeInPath
            return expanded.hasPrefix("/") ? expanded : cwd.appending(path: expanded).standardized.path
        }
        request = ["type": name == "hush_save" ? "save" : "update"]
        for key in ["id", "kind", "title", "username", "url", "notes"] { if let value = arguments[key] as? String { request[key] = value } }
        if let path = arguments["password_file"] as? String, !path.isEmpty { request["password_file"] = absolute(path) }
        request["secret_fields"] = (arguments["secret_fields"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? String).map(absolute) }
        request["fields"] = (arguments["fields"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
        request["attachments"] = (arguments["attachments"] as? [Any] ?? []).compactMap { ($0 as? String).map(absolute) }
        request["remove_fields"] = (arguments["remove_fields"] as? [Any] ?? []).compactMap { $0 as? String }
    case "hush_delete": request = ["type": "delete", "id": arguments["id"] as? String ?? ""]
    case "hush_unlock": request = ["type": "unlock"]
    default: return ("Unknown tool \(name).", true)
    }
    // Si falta (un cliente con la lista de herramientas antigua), Hush avisa de que no ha dicho para qué.
    if let reason = arguments["reason"] as? String { request["reason"] = String(reason.unicodeScalars.prefix(2000)) }
    let reply = ask(request)
    if let error = reply["error"] as? String {
        // «t3» no dice de qué Ardia es, y una «tab-…» que no tiene ninguna abierta se ha buscado en `browse`.
        let ardia = (request["tab"] as? String)?.wholeMatch(of: #/t[0-9]+|tab-.*/#) != nil && (error == "no-browse" || error.hasPrefix("browse-"))
        return (ardia ? "No open browser has that tab, so nothing was filled. For Ardia, pass the `tab-…` id from `ardia browse tab list` (not t1, t2…), with Ardia open and Settings → Plugins → Command Line on. Private windows do not work." : explain(error), true)
    }
    let data = (try? JSONSerialization.data(withJSONObject: reply, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
    return (String(decoding: data, as: UTF8.self), false)
}

// MARK: JSON-RPC por la entrada estándar

let outputLock = NSLock()

func send(_ message: [String: Any]) {
    guard var data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { return }
    data.append(0x0A)
    outputLock.withLock { _ = writeAll(STDOUT_FILENO, data) }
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
            "instructions": "Hush is the user's password manager. Use hush_search to find a login. To log in, call hush_fill with the entry id to reserve an extension tab, or pass a tab from browse or from Ardia (its `tab-…` id in `ardia browse tab list`). Hush types the username and password into the page, you never see the password. To use a password or API key anywhere else (terminal, scripts, ssh…), call hush_secret and read the pipe it returns only inside the command that needs it, never printing it. hush_get gives the username, current 2FA code and notes. To pay with a saved card, open the checkout with browse or `ardia browse` and call hush_fill with the card's id and the tab: the user approves each fill with Touch ID, you never get the number, CVV or PIN, and Hush never presses Pay. To create, change or delete entries (logins, API keys, notes, cards, key files like .p8) without seeing secrets, use hush_save, hush_update and hush_delete with file paths; the user confirms each with Touch ID and can always undo. Always pass `reason`: the user reads it in the Touch ID prompt to decide. Private entries are never returned.",
        ]])
    case "ping":
        send(["jsonrpc": "2.0", "id": id, "result": [String: Any]()])
    case "tools/list":
        send(["jsonrpc": "2.0", "id": id, "result": ["tools": tools]])
    case "tools/call":
        // Cada llamada en su hilo: mientras una espera tu Touch ID, el agente puede seguir buscando.
        Thread.detachNewThread {
            let result = callTool(params["name"] as? String ?? "", params["arguments"] as? [String: Any] ?? [:])
            send(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": result.text]], "isError": result.isError]])
        }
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
