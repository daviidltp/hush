import BovedaCore
import Foundation
import LocalAuthentication
import Security

/// Cada autorización se vincula al agente y a un identificador nuevo. Al revocarla
/// se olvida el identificador incluso si el llavero está bloqueado.
@MainActor
enum AgentPermission {
    private static func preference(_ key: String) -> String { "agentAutomatic." + key }

    private static func query(_ key: String, _ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Hush") + ".agentPermission",
         kSecAttrAccount as String: key + "|" + id]
    }

    static func automatic(_ key: String) -> Bool {
        guard let id = UserDefaults.standard.string(forKey: preference(key)) else { return false }
        var request = query(key, id)
        let context = LAContext()
        context.interactionNotAllowed = true
        request[kSecUseAuthenticationContext as String] = context
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        return SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess
            && (item as? Data) == Data(key.utf8)
    }

    static func revoke(_ key: String) {
        guard let id = UserDefaults.standard.string(forKey: preference(key)) else { return }
        UserDefaults.standard.removeObject(forKey: preference(key))
        SecItemDelete(query(key, id) as CFDictionary)
    }

    static func allow(_ key: String, name: String) async throws {
        let reason = L("permitir que «\(name)» use contraseñas y campos protegidos sin preguntar en las cuentas que no marques")
        guard try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason),
              Preferences.agentsEnabled, AgentBridge.approved[key] != nil else { return }
        revoke(key)
        let id = UUID().uuidString
        var request = query(key, id)
        request[kSecValueData as String] = Data(key.utf8)
        let status = SecItemAdd(request as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        UserDefaults.standard.set(id, forKey: preference(key))
    }
}
