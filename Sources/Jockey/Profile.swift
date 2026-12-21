import Foundation

struct Profile: Identifiable, Codable, Equatable {
    var id = UUID()
    var label = "", address = "", login = "", port = "22", key = "", group = ""
    var favorite = false
    var connectSeconds: Int?
    var probeSeconds: Int?
    var missedProbes: Int?
    var timingValid: Bool {
        (1...600).contains(connectSeconds ?? 15) &&
        (0...3600).contains(probeSeconds ?? 30) &&
        (1...20).contains(missedProbes ?? 3)
    }
    var title: String { label.isEmpty ? address : label }
    var valid: Bool {
        timingValid && address.range(of: #"^[A-Za-z0-9_:][A-Za-z0-9_.:-]*\z"#, options: .regularExpression) != nil &&
        (login.isEmpty || login.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_.-]*\z"#, options: .regularExpression) != nil) &&
        (UInt16(port) ?? 0) > 0 && (key.isEmpty || key.hasPrefix("/"))
    }
    func arguments(sftp: Bool) -> [String] {
        var a = [sftp ? "-P" : "-p", port]
        if !key.isEmpty { a += ["-i", key, "-o", "IdentitiesOnly=yes"] }
        if let timeout = connectSeconds { a += ["-o","ConnectTimeout=" + String(timeout)] }
        if let interval = probeSeconds {
            a += ["-o","ServerAliveInterval=" + String(interval)]
            if interval > 0 { a += ["-o","ServerAliveCountMax=" + String(missedProbes ?? 3)] }
        }
        let host = sftp && address.contains(":") ? "[" + address + "]" : address
        let destination = (login.isEmpty ? "" : login + "@") + host
        return a + ["--", destination]
    }
}

struct HostSection: Identifiable {
    let id: String
    let hosts: [Profile]
    static func names(_ hosts: [Profile]) -> [String] {
        Set(hosts.map { $0.group.trimmingCharacters(in:.whitespacesAndNewlines) })
            .filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    static func grouped(_ hosts: [Profile]) -> [HostSection] {
        let buckets = Dictionary(grouping:hosts) { $0.group.trimmingCharacters(in:.whitespacesAndNewlines) }
        return (names(hosts) + [""]).compactMap { key in
            guard let items = buckets[key] else { return nil }
            return HostSection(id:key,hosts:items)
        }
    }
}
