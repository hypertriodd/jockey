import XCTest
import Combine
@testable import Jockey

final class TransferProgressTests: XCTestCase {
    func testTextSpeedAndTimeLeft() {
        var p = TransferProgress(total:100_000_000)
        p.update(10_000_000,at:0)
        XCTAssertNil(p.rate)
        for t in 1...5 { p.update(10_000_000 + Int64(t) * 1_000_000,at:Double(t)) }
        XCTAssertEqual(p.rate,1_000_000)
        XCTAssertTrue(p.text.hasPrefix("15% · ") && p.text.hasSuffix("/s · about 2 min left"),p.text)
        p.update(5,at:6)
        XCTAssertEqual(p.done,15_000_000)
        p.update(200_000_000,at:7)
        XCTAssertEqual(p.fraction,1)
        XCTAssertEqual(p.text,"Finishing…")
        XCTAssertEqual(TransferProgress.remaining(30),"less than a minute left")
        XCTAssertEqual(TransferProgress.remaining(3700),"about 1 h 2 min left")
    }
    /// A real, speed-limited `sftp` upload of a file and a folder to a local server.
    func testFollowsARunningUpload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath:root) }
        try FileManager.default.createDirectory(atPath:root + "/in/folder/sub",withIntermediateDirectories:true)
        try FileManager.default.createDirectory(atPath:root + "/out",withIntermediateDirectories:true)
        let names = ["one.bin","folder/two.bin","folder/sub/three.bin","folder/four.bin"]
        for name in names { try Data(count:3_000_000).write(to:URL(fileURLWithPath:root + "/in/" + name)) }
        let paths = [root + "/in/one.bin",root + "/in/folder"]
        let plan = UploadPlan(paths:paths)
        XCTAssertEqual(plan.total,12_000_000)
        // 32,000 Kbit/s: about three seconds.
        let sftp = SFTPClient(arguments:["-l","32000","-D","/usr/libexec/sftp-server"])
        let lines = paths.compactMap { SFTPBatch.upload($0,into:root + "/out") }
        let upload = Task { await sftp.run(lines) }
        var seen: [Int64] = []
        let end = Date().addingTimeInterval(20)
        while Date() < end {
            if let done = plan.done(sftp.openFiles()) { seen.append(done) } else if !seen.isEmpty { break }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        let r = await upload.value
        XCTAssertTrue(r.ok,r.error)
        XCTAssertEqual(seen,seen.sorted())
        XCTAssertGreaterThan(Set(seen).count,8)
        XCTAssertGreaterThan(seen.last ?? 0,9_000_000)
        XCTAssertNil(plan.done(sftp.openFiles()))
    }
    func testUnknownTotalShowsAmountOnly() {
        var p = TransferProgress(total:nil)
        for t in 0...4 { p.update(Int64(t) * 2_000_000,at:Double(t)) }
        XCTAssertNil(p.fraction)
        XCTAssertFalse(p.finishing)
        XCTAssertTrue(p.text.hasSuffix("/s"),p.text)
    }
    /// A real, speed-limited download of a file and a folder that merges into an existing one.
    @MainActor func testBrowserShowsDownloadProgress() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath:root) }
        try FileManager.default.createDirectory(atPath:root + "/server/a dir/sub",withIntermediateDirectories:true)
        try FileManager.default.createDirectory(atPath:root + "/mac/a dir",withIntermediateDirectories:true)
        for name in ["one.bin","a dir/two.bin","a dir/sub/three.bin"] {
            try Data(count:4_000_000).write(to:URL(fileURLWithPath:root + "/server/" + name))
        }
        let sftp = SFTPClient(arguments:["-l","24000","-D","/usr/libexec/sftp-server"])
        let size = await DownloadPlan.size(ofFolders:[root + "/server"],client:sftp)
        XCTAssertEqual(size,12_000_000)
        let missing = await DownloadPlan.size(ofFolders:[root + "/none"],client:sftp)
        XCTAssertNil(missing)
        try Data(count:7_000_000).write(to:URL(fileURLWithPath:root + "/mac/a dir/old.bin"))
        // Older than the two seconds of slack.
        try await Task.sleep(nanoseconds:3_100_000_000)

        let saved = UserDefaults.standard.string(forKey:FileBrowser.localFolderKey)
        defer { UserDefaults.standard.set(saved,forKey:FileBrowser.localFolderKey) }
        let browser = FileBrowser(host:Profile(address:"dev.example"),client:sftp)
        browser.openLocal(root + "/mac")
        let listed = await browser.listRemote(root + "/server")
        XCTAssertTrue(listed)
        var seen: [TransferProgress] = []
        let watch = browser.$progress.sink { if let p = $0 { seen.append(p) } }
        await browser.download(paths:[root + "/server/one.bin",root + "/server/a dir"])
        watch.cancel()
        XCTAssertNil(browser.problem)
        XCTAssertNil(browser.progress)
        XCTAssertGreaterThan(seen.count,4)
        XCTAssertEqual(seen.last?.total,12_000_000)
        XCTAssertLessThan(seen.first?.done ?? .max,5_000_000)
        XCTAssertGreaterThan(seen.last?.done ?? 0,8_000_000)
        XCTAssertNotNil(seen.last?.rate)
    }
}
