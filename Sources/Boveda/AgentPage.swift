import BovedaCore
import Darwin
import Foundation
import os
import Security

/// La pestaña donde rellena `hush_fill`, y cómo se ejecuta un script en ella: con `browse` o con la orden de Ardia.
/// El script va por la entrada estándar: lo que lleva (la contraseña, al rellenar) no sale en la lista de procesos ni
/// toca el disco.
struct AgentPage: Sendable {
    let driver: BrowseFill.Driver
    private let tab: String
    /// El programa (`browse` o `ardia`).
    private let executable: String
    /// Carpeta de datos de la Ardia que tiene la pestaña.
    private var ardiaFolder = ""

    /// Quién maneja la pestaña, o el código de error si no está lo que hace falta. `browse` es la ruta que encontró
    /// `hush-agent` en el PATH del agente; sin ella se usa donde lo instala `browse install`.
    static func find(_ tab: String, browse: String? = nil) async -> Result<AgentPage, Failure> {
        guard BrowseFill.isValidTab(tab) else { return .failure(Failure(code: "bad-tab")) }
        // Un nombre elegido en `browse` también puede empezar así: es de Ardia si una de las abiertas tiene esa pestaña
        // (puede haber otra aparte, solo para los agentes).
        if tab.hasPrefix("tab-"), let page = await Task.detached(priority: .userInitiated, operation: { () -> AgentPage? in
            guard let command = Ardia.command() else { return nil }
            for folder in Ardia.openFolders() {
                let page = AgentPage(driver: .ardia(tab: tab), tab: tab, executable: command, ardiaFolder: folder)
                if await page.ardia(["windows", "--json"])?.contains("\"\(tab)\"") == true { return page }
            }
            return nil
        }).value { return .success(page) }
        return locateBrowse(browse).map { .success(AgentPage(driver: .browse, tab: tab, executable: $0)) } ?? .failure(Failure(code: "no-browse"))
    }

    struct Failure: Error { let code: String }

    private static func locateBrowse(_ suggested: String?) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [suggested, "\(home)/.local/bin/browse", "/opt/homebrew/bin/browse", "/usr/local/bin/browse"]
        return candidates.compactMap { $0 }.first { path in
            path.hasPrefix("/") && (path as NSString).lastPathComponent == "browse" && FileManager.default.isExecutableFile(atPath: path)
        }
    }

    /// Mira la pestaña con un script sin secretos. Si falla, el código lleva el error de la orden.
    func look(_ script: String) async -> Result<[BrowseFill.Frame], Failure> {
        let ardia = driver != .browse
        guard let output = await run(script) else { return .failure(Failure(code: ardia ? "missing-ardia" : "no-browse")) }
        guard let result = BrowseFill.result(in: output, from: driver) else {
            return .failure(Failure(code: (ardia ? "ardia-" : "browse-") + BrowseFill.errorLine(in: output, from: driver)))
        }
        return .success(BrowseFill.frames(in: result))
    }

    /// Lo que devuelve un script, o nil si falló. Con los que llevan secretos no se mira nada más de la salida.
    func result(of script: String) async -> [String: Any]? {
        await run(script).flatMap { BrowseFill.result(in: $0, from: driver) }
    }

    /// Salida de la orden (normal y de errores juntas), o nil si no se pudo lanzar. Se corta a los 40 segundos.
    private func run(_ script: String) async -> String? {
        if driver == .browse {
            return await Self.launch(executable, ["execute", "--tab", tab, "--file", "-", "--timeoutMs", "30000"], input: script)
        }
        // Una sesión propia y de un solo uso: no cambia la pestaña con la que trabaja el agente ni se cruza con otro
        // relleno, y al cerrarla termina el proceso de Ardia por el que pasó el script.
        let session = ["--session", "hush-\(UUID().uuidString.prefix(8).lowercased())", "browse"]
        let output = await ardia(session + ["script", "--json", "--max-output", "0", "--timeout", "30s", "-"], input: script)
        _ = await ardia(session + ["close"])
        return output
    }

    /// Lanza la orden de Ardia. La firma se comprueba cada vez: entre mirar y rellenar puede pasar un Touch ID de minutos.
    private func ardia(_ arguments: [String], input: String = "") async -> String? {
        guard Ardia.isGenuine(command: executable) else { return nil }
        return await Self.launch(executable, arguments, Ardia.environment(folder: ardiaFolder), input: input)
    }

    private static func launch(_ executable: String, _ arguments: [String], _ environment: [String: String]? = nil, input text: String = "") async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                if let environment { process.environment = environment }
                let input = Pipe(), output = Pipe()
                process.standardInput = input
                process.standardOutput = output
                process.standardError = output
                do { try process.run() } catch { return continuation.resume(returning: nil) }
                let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 40, execute: stop)
                try? input.fileHandleForWriting.write(contentsOf: Data(text.utf8))
                try? input.fileHandleForWriting.close()
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                stop.cancel()
                continuation.resume(returning: String(decoding: data, as: UTF8.self))
            }
        }
    }
}

/// La Ardia instalada y las que están abiertas. Nada de esto lo dice el agente: la orden y el navegador tienen que
/// llevar la firma de Ardia, y la carpeta de datos es la que tiene abierta el propio navegador.
enum Ardia {
    private static let signature = "anchor apple generic and certificate leaf[subject.OU] = \"U5L5T3NGVV\""
    /// El navegador. Con la misma firma van también su orden y sus ayudantes.
    static let browser = "\(signature) and identifier \"com.ardia.browser\""

    private static var support: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support") }
    private static var defaultFolder: String { support.appending(path: "com.ardia.browser").path }

    /// La orden `ardia`, donde la instala Ardia, con los enlaces ya resueltos.
    static func command() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [support.appending(path: "Ardia/ProgramsV3/cli/current/bin/ardia"), home.appending(path: ".local/bin/ardia")]
            .map { $0.resolvingSymlinksInPath().path }.first(where: isGenuine(command:))
    }

    /// `ardia` es un lanzador: el programa de verdad es `ardia-core`, que usa además lo que tiene al lado y en `libexec`.
    /// Todo tiene que llevar la firma de Ardia.
    static func isGenuine(command path: String) -> Bool {
        let bin = URL(fileURLWithPath: path).deletingLastPathComponent()
        guard let files = try? [bin, bin.deletingLastPathComponent().appending(path: "libexec")].flatMap({
            try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)
        }) else { return false }
        return Set(files.map(\.lastPathComponent)).isSuperset(of: ["ardia", "ardia-core"]) && files.allSatisfy(isSigned)
    }

    /// Archivos ya comprobados. Leer entero `ardia-core` (90 MB) tarda medio segundo y se mira varias veces por relleno:
    /// si no ha cambiado ni su contenido ni sus datos (`ctime`, que no se puede poner a mano), sigue siendo el mismo.
    private static let checked = OSAllocatedUnfairLock<Set<String>>(initialState: [])

    private static func isSigned(_ file: URL) -> Bool {
        var info = stat()
        guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return false }
        let identity = "\(file.path)|\(info.st_dev)|\(info.st_ino)|\(info.st_size)|\(info.st_ctimespec.tv_sec).\(info.st_ctimespec.tv_nsec)"
        if checked.withLock({ $0.contains(identity) }) { return true }
        var code: SecStaticCode?
        var requirement: SecRequirement?
        // Los dos programas van firmados con su nombre: otro de Ardia no vale en su lugar.
        let name = file.lastPathComponent
        let rule = name.hasPrefix("ardia") && !name.contains(".") ? "\(signature) and identifier \"\(name)\"" : signature
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess else { return false }
        checked.withLock { _ = $0.insert(identity) }
        return true
    }

    /// Variables para la orden, y ninguna más: con `ARDIA_WS` o `ARDIA_PORT`, por ejemplo, hablaría con otro navegador.
    static func environment(folder: String) -> [String: String] {
        ["HOME": FileManager.default.homeDirectoryForCurrentUser.path, "USER": NSUserName(), "TMPDIR": NSTemporaryDirectory(),
         "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "ARDIA_DATA_DIR": folder, "ARDIA_TELEMETRY": "0"]
    }

    /// Carpetas de datos de las Ardias abiertas, primero la de siempre.
    static func openFolders() -> [String] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        let folders = pids.prefix(max(0, Int(count))).filter { pid in
            var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
            return proc_pidpath(pid, &path, UInt32(path.count)) > 0 && String(cString: path).hasSuffix("/MacOS/Ardia")
                && BrowserBridge.isSigned(pid, browser)
        }.compactMap(folder(of:))
        return folders.filter { $0 == defaultFolder } + folders.filter { $0 != defaultFolder }
    }

    /// Cada Ardia mantiene abierto `ardia.lock` en su carpeta de datos.
    private static func folder(of pid: pid_t) -> String? {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return nil }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 32)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
        let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        for fd in fds.prefix(max(0, Int(got)) / stride) where fd.proc_fdtype == PROX_FDTYPE_VNODE {
            var info = vnode_fdinfowithpath()
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { continue }
            let path = withUnsafeBytes(of: &info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if path.hasSuffix("/ardia.lock") { return String(path.dropLast("/ardia.lock".count)) }
        }
        return nil
    }
}
