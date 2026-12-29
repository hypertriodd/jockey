import Foundation

struct Profile: Identifiable, Codable, Equatable {
    var id = UUID()
    var label = "", address = "", login = "", port = "22", key = "", group = ""
    var favorite = false
    var connectSeconds: Int?
    var probeSeconds: Int?
    var missedProbes: Int?
    /// Saved port forwards; nil when there are none (older saved hosts have no such key).
    var tunnels: [Tunnel]?
    /// True when this host may use `legacyOptions`; nil when off (older saved hosts have no such key).
    var legacyAlgorithms: Bool?
    /// Adds what old routers and switches need after OpenSSH's own defaults, so a server
    /// that offers something stronger still gets it.
    static let legacyOptions = [
        "-o","KexAlgorithms=+diffie-hellman-group14-sha1,diffie-hellman-group-exchange-sha1,diffie-hellman-group1-sha1",
        "-o","HostKeyAlgorithms=+ssh-rsa",
        "-o","PubkeyAcceptedAlgorithms=+ssh-rsa",
        "-o","Ciphers=+aes256-cbc,aes192-cbc,aes128-cbc,3des-cbc"]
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
    /// `keepalive` adds Jockey's default probes (every 30 s, 3 missed) when neither this
    /// host's Session handling nor the person's SSH configuration sets ServerAliveInterval.
    func arguments(sftp: Bool, keepalive: Bool = false) -> [String] {
        var a = [sftp ? "-P" : "-p", port]
        if !key.isEmpty { a += ["-i", key, "-o", "IdentitiesOnly=yes"] }
        if let timeout = connectSeconds { a += ["-o","ConnectTimeout=" + String(timeout)] }
        if let interval = probeSeconds {
            a += ["-o","ServerAliveInterval=" + String(interval)]
            if interval > 0 { a += ["-o","ServerAliveCountMax=" + String(missedProbes ?? 3)] }
        } else if keepalive {
            a += ["-o","ServerAliveInterval=" + String(SSHKeepalive.interval),
                  "-o","ServerAliveCountMax=" + String(SSHKeepalive.missed)]
        }
        if legacyAlgorithms == true { a += Self.legacyOptions }
        let host = sftp && address.contains(":") ? "[" + address + "]" : address
        let destination = (login.isEmpty ? "" : login + "@") + host
        return a + ["--", destination]
    }
}

/// Idle SSH connections send nothing, so routers, VPNs and firewalls drop them and the
/// tab freezes; keystrokes typed meanwhile arrive in a burst later. Jockey therefore
/// probes by default unless the person configured keepalive themselves.
enum SSHKeepalive {
    static let interval = 30
    static let missed = 3

    /// Whether `ssh -G` (reads configuration, does not connect) reports a ServerAliveInterval.
    static func configured(for host: Profile) -> Bool {
        let probe = Process()
        probe.executableURL = URL(fileURLWithPath:"/usr/bin/ssh")
        probe.arguments = ["-G"] + host.arguments(sftp:false)
        let out = Pipe()
        probe.standardOutput = out
        probe.standardError = FileHandle.nullDevice
        probe.standardInput = FileHandle.nullDevice
        do { try probe.run() } catch { return false }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        probe.waitUntilExit()
        guard probe.terminationStatus == 0 else { return false }
        return intervalIsSet(String(decoding:data,as:UTF8.self))
    }

    /// Parses `ssh -G` output: true when serveraliveinterval is greater than zero.
    static func intervalIsSet(_ config: String) -> Bool {
        for line in config.split(separator:"\n") {
            let parts = line.split(separator:" ",maxSplits:1)
            if parts.count == 2, parts[0].lowercased() == "serveraliveinterval" {
                return (Int(parts[1].trimmingCharacters(in:.whitespaces)) ?? 0) > 0
            }
        }
        return false
    }

    /// True when Jockey should add its default probes for `host`.
    static func needed(for host: Profile) -> Bool {
        host.probeSeconds == nil && !configured(for:host)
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
