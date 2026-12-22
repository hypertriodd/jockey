import Security
import Foundation

struct Credential {
    let host: Profile
    var account: String {
        let oldID = (UserDefaults.standard.dictionary(forKey:"legacyCredentialIDs") as? [String:String])?[host.id.uuidString]
        return [oldID == nil ? "personal" : "team",oldID ?? host.id.uuidString,host.login,host.address,host.port].joined(separator:"|")
    }
    var item: LocalSecret {
        LocalSecret(service:"local.cove.ssh.password",account:account,label:"Jockey · " + host.login + "@" + host.address)
    }
    func write(_ password: String) throws { try item.write(password) }
    func read() throws -> Data { try item.read() }
    /// Whether a password is saved, without reading it (no Keychain access prompt).
    var exists: Bool { item.exists }
    func remove() throws { try item.remove() }
}

struct LocalSecret {
    let service: String
    let account: String
    let label: String
    static let ai = LocalSecret(service:"local.jockey.openai",account:"personal",label:"Jockey · OpenAI API key")
    private var query: [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:service,
         kSecAttrAccount as String:account,
         kSecAttrSynchronizable as String:false]
    }
    private func check(_ code: OSStatus) throws {
        guard code == errSecSuccess else { throw NSError(domain:NSOSStatusErrorDomain,code:Int(code)) }
    }
    func write(_ password: String) throws {
        let data = Data(password.utf8)
        let fields = [kSecValueData as String:data]
        let result = SecItemUpdate(query as CFDictionary,fields as CFDictionary)
        if result == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = label
            try check(SecItemAdd(item as CFDictionary,nil))
        } else { try check(result) }
    }
    /// Changes the name shown in Keychain Access; the password is not read.
    func relabel() {
        _ = SecItemUpdate(query as CFDictionary,[kSecAttrLabel as String:label] as CFDictionary)
    }
    func remove() throws {
        let result = SecItemDelete(query as CFDictionary)
        if result != errSecItemNotFound { try check(result) }
    }
    var exists: Bool {
        var request = query
        request[kSecReturnAttributes as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(request as CFDictionary,nil) == errSecSuccess
    }
    func read() throws -> Data {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        try check(SecItemCopyMatching(request as CFDictionary,&result))
        guard let data = result as? Data, !data.isEmpty,
              !data.contains(where: { $0 < 32 || $0 == 127 }) else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }
}
