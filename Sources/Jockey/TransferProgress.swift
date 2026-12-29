import Foundation

/// `sftp` prints no progress in batch mode, so Jockey asks macOS how far the running
/// `sftp` has read into the local file. Nothing extra is sent to the server.
struct OpenFile: Equatable {
    struct ID: Hashable { let device: UInt32, inode: UInt64 }
    let id: ID
    let offset: Int64

    /// Regular files that `pid`, a process of this user, has open.
    static func list(pid: pid_t) -> [OpenFile] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating:proc_fdinfo(),count:256)
        let bytes = proc_pidinfo(pid,PROC_PIDLISTFDS,0,&fds,Int32(fds.count * stride))
        guard bytes > 0 else { return [] }
        return fds.prefix(Int(bytes) / stride).compactMap { fd in
            guard fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) else { return nil }
            var info = vnode_fdinfo()
            let size = Int32(MemoryLayout<vnode_fdinfo>.size)
            guard proc_pidfdinfo(pid,fd.proc_fd,PROC_PIDFDVNODEINFO,&info,size) == size else { return nil }
            let stat = info.pvi.vi_stat
            guard stat.vst_mode & S_IFMT == S_IFREG else { return nil }
            return OpenFile(id:ID(device:stat.vst_dev,inode:stat.vst_ino),offset:info.pfi.fi_offset)
        }
    }
}

/// The files of one upload in the order `sftp` sends them.
struct UploadPlan {
    private(set) var total: Int64 = 0
    private var files: [OpenFile.ID:(before: Int64, size: Int64)] = [:]

    init(paths: [String]) { for path in paths { add(path,top:true) } }

    /// Folders are read in directory order, as `sftp put -R` does.
    private mutating func add(_ path: String, top: Bool) {
        var s = stat()
        guard (top ? stat(path,&s) : lstat(path,&s)) == 0 else { return }
        if s.st_mode & S_IFMT == S_IFDIR {
            for name in (try? FileManager.default.contentsOfDirectory(atPath:path)) ?? [] {
                add(FilePath.join(path,name),top:false)
            }
        } else if s.st_mode & S_IFMT == S_IFREG {
            let id = OpenFile.ID(device:UInt32(bitPattern:s.st_dev),inode:s.st_ino)
            if files[id] == nil { files[id] = (total,Int64(s.st_size)) }
            total += Int64(s.st_size)
        }
    }

    /// Bytes read so far, or nil when none of the open files belongs to this upload.
    func done(_ open: [OpenFile]) -> Int64? {
        open.compactMap { file in files[file.id].map { $0.before + min(max(file.offset,0),$0.size) } }.max()
    }
}

/// Measures a download by the files it has written on this Mac.
struct DownloadPlan {
    let paths: [String]
    let started: Date

    /// `names` are the items being downloaded into `folder`.
    init(names: [String], into folder: String, started: Date = Date()) {
        paths = names.map { FilePath.join(folder,$0) }
        self.started = started
    }

    /// Bytes in files changed since the start, so files that were already in a folder
    /// being merged into don't count. Two seconds of slack cover coarse disk timestamps.
    func done() -> Int64 {
        let since = Int(started.timeIntervalSince1970) - 2
        return paths.reduce(0) { $0 + Self.size($1,since:since,top:true) }
    }
    private static func size(_ path: String, since: Int, top: Bool) -> Int64 {
        var s = stat()
        guard (top ? stat(path,&s) : lstat(path,&s)) == 0 else { return 0 }
        if s.st_mode & S_IFMT == S_IFDIR {
            return ((try? FileManager.default.contentsOfDirectory(atPath:path)) ?? [])
                .reduce(0) { $0 + size(FilePath.join(path,$1),since:since,top:false) }
        }
        return s.st_mode & S_IFMT == S_IFREG && s.st_ctimespec.tv_sec >= since ? Int64(s.st_size) : 0
    }

    /// Bytes in folders on the server, or nil when they can't all be listed.
    static func size(ofFolders folders: [String], client: SFTPClient) async -> Int64? {
        var total: Int64 = 0, level = folders, seen = 0
        while !level.isEmpty {
            seen += level.count
            let commands = level.compactMap(SFTPBatch.list)
            guard seen <= 5000, commands.count == level.count, !Task.isCancelled else { return nil }
            let r = await client.run(commands)
            // sftp repeats each command before its output.
            let outputs = ("\n" + r.output).components(separatedBy:"\nsftp> ").dropFirst()
            guard r.ok, outputs.count >= level.count else { return nil }
            var next: [String] = []
            for (folder,output) in zip(level,outputs) {
                for e in SFTPBatch.listing(output,folder:folder) {
                    if e.kind == .folder { next.append(FilePath.join(folder,e.name)) }
                    else if e.kind == .file { total += e.size }
                }
            }
            level = next
        }
        return total
    }
}

/// What the status bar shows during an upload or download.
struct TransferProgress: Equatable {
    /// nil while a download's size is unknown: then only the amount and speed are shown.
    var total: Int64?
    private(set) var done: Int64 = 0
    /// Bytes per second over the last few seconds; nil until there is enough to go by.
    private(set) var rate: Double?
    private var start: TimeInterval?
    private var samples: [Sample] = []
    private struct Sample: Equatable { let time: TimeInterval, done: Int64 }

    init(total: Int64?) { self.total = total }

    mutating func update(_ bytes: Int64, at time: TimeInterval) {
        done = max(done,min(bytes,total ?? bytes))
        let first = start ?? time
        start = first
        // sftp first reads ahead as fast as the disk allows; leave that out of the speed.
        guard time - first >= 1 else { return }
        samples.append(Sample(time:time,done:done))
        samples.removeAll { time - $0.time > 10 }
        if let old = samples.first, time - old.time >= 2 { rate = Double(done - old.done) / (time - old.time) }
    }

    var fraction: Double? {
        guard let total else { return nil }
        return total > 0 ? Double(done) / Double(total) : 0
    }

    /// Everything was read, but the last blocks may still be on their way.
    var finishing: Bool { total.map { done >= $0 } ?? false }

    var text: String {
        if finishing { return "Finishing…" }
        let size = { (n: Int64) in ByteCountFormatter.string(fromByteCount:n,countStyle:.file) }
        var parts = [size(done)]
        if let total, let fraction { parts = [String(Int(fraction * 100)) + "%",size(done) + " of " + size(total)] }
        if let rate {
            parts.append(size(Int64(rate)) + "/s")
            if let total, rate >= 1 { parts.append(Self.remaining(Double(total - done) / rate)) }
        }
        return parts.joined(separator:" · ")
    }

    static func remaining(_ seconds: Double) -> String {
        if seconds < 60 { return "less than a minute left" }
        let minutes = Int((min(seconds,359_999) / 60).rounded(.up))
        return minutes < 60 ? "about \(minutes) min left" : "about \(minutes / 60) h \(minutes % 60) min left"
    }
}
