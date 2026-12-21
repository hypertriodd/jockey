import XCTest
@testable import Jockey

final class FileTransferTests: XCTestCase {
    func testDirections() throws {
        let h = Profile(address:"::1",login:"dev",port:"2222",key:"/tmp/a key")
        var job = FileTransfer(host:h,local:"/tmp/my file",remote:"/var/log/app.log")
        XCTAssertEqual(job.arguments,["-s","-P","2222","-i","/tmp/a key","-o","IdentitiesOnly=yes","--",job.local,"dev@[::1]:/var/log/app.log"])
        job.method = .scp
        job.upload = false
        let args = try XCTUnwrap(job.arguments)
        XCTAssertEqual(args.first,"-O")
        XCTAssertEqual(Array(args.suffix(2)),["dev@[::1]:/var/log/app.log",job.local])
    }
    func testUnsafePaths() {
        var job = FileTransfer(host:Profile(address:"example.org"),local:"/tmp/data")
        for bad in ["relative","/tmp/*","/tmp/../data","/tmp/log\n"] {
            job.remote = bad
            XCTAssertNil(job.arguments)
        }
        job.remote = "/tmp/file name"
        XCTAssertNotNil(job.arguments)
        job.method = .scp
        for bad in ["/tmp/file name","/tmp/;echo","/tmp/$(date)"] {
            job.remote = bad
            XCTAssertNil(job.arguments)
        }
    }
    @MainActor func testMigration() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        var a = DirectoryState(), b = DirectoryState()
        var h = Profile(address:"one.example")
        a.edit(h)
        h.address = "two.example"
        b.edit(h)
        defaults.set(try JSONEncoder().encode(a),forKey:"directory.v2")
        defaults.set(try JSONEncoder().encode(b),forKey:"team.directory.v2")
        defaults.set("/old",forKey:"syncFolder")
        let first = HostBook(defaults:defaults)
        XCTAssertTrue(first.path.isEmpty)
        XCTAssertEqual(first.state.hosts.map { $0.address }.sorted(),["one.example","two.example"])
        let second = HostBook(defaults:defaults)
        XCTAssertEqual(second.state.records,first.state.records)
    }
}
