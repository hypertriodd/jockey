import XCTest
@testable import Jockey

final class SessionHandlingTests: XCTestCase {
    func testOptions() throws {
        var h = Profile(address:"dev.example")
        XCTAssertEqual(h.arguments(sftp:false),["-p","22","--","dev.example"])
        h.connectSeconds = 15
        h.probeSeconds = 30
        h.missedProbes = 3
        let settings = ["-o","ConnectTimeout=15","-o","ServerAliveInterval=30","-o","ServerAliveCountMax=3"]
        for transfer in [false,true] {
            XCTAssertEqual(h.arguments(sftp:transfer),[transfer ? "-P" : "-p","22"] + settings + ["--","dev.example"])
        }
        let job = FileTransfer(host:h,local:"/tmp/a",remote:"/tmp/b")
        XCTAssertTrue(try XCTUnwrap(job.arguments).contains("ServerAliveInterval=30"))
        XCTAssertEqual(try JSONDecoder().decode(Profile.self,from:JSONEncoder().encode(h)),h)
        h.probeSeconds = 0
        XCTAssertTrue(h.arguments(sftp:false).contains("ServerAliveInterval=0"))
        XCTAssertFalse(h.arguments(sftp:false).contains("ServerAliveCountMax=3"))
        h.connectSeconds = -1
        XCTAssertFalse(h.valid)
    }
}
