import XCTest
@testable import Jockey

final class ProfileTests: XCTestCase {
    func testDefaultKeepaliveOnlyWithoutOverride() {
        var h = Profile(); h.address = "192.0.2.10"; h.login = "tester"
        XCTAssertFalse(h.arguments(sftp:false).contains("ServerAliveInterval=30"))
        let probed = h.arguments(sftp:false,keepalive:true)
        XCTAssertTrue(probed.contains("ServerAliveInterval=30") && probed.contains("ServerAliveCountMax=3"))
        XCTAssertEqual(Array(probed.suffix(2)),["--","tester@192.0.2.10"])
        h.probeSeconds = 45
        XCTAssertFalse(h.arguments(sftp:false,keepalive:true).contains("ServerAliveInterval=30"))
        XCTAssertFalse(SSHKeepalive.needed(for:h))
    }
    func testParsesServerAliveIntervalFromSSHConfig() {
        XCTAssertTrue(SSHKeepalive.intervalIsSet("user x\nserveraliveinterval 60\n"))
        XCTAssertFalse(SSHKeepalive.intervalIsSet("serveraliveinterval 0\n"))
        XCTAssertFalse(SSHKeepalive.intervalIsSet("hostname x\n"))
    }
    func testInput() {
        var p = Profile()
        for bad in ["", "-oProxyCommand=foo", "foo bar", "foo;bar", "foo\n"] {
            p.address = bad
            XCTAssertFalse(p.valid)
        }
        p.address = "my-server.local"
        XCTAssertTrue(p.valid)
        for bad in ["0","65536","abc"] {
            p.port = bad
            XCTAssertFalse(p.valid)
        }
    }
    func testLegacyFieldsAreIgnored() throws {
        let h = Profile(address:"dev.example",login:"dev")
        let bytes = try JSONEncoder().encode(h)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with:bytes) as? [String:Any])
        object["tmux"] = "legacy"
        object["screen"] = "previous"
        let restored = try JSONDecoder().decode(Profile.self,from:JSONSerialization.data(withJSONObject:object))
        XCTAssertEqual(restored,h)
        XCTAssertEqual(restored.arguments(sftp:false),["-p","22","--","dev@dev.example"])
    }
    func testCommands() throws {
        let p = Profile(address:"::1",login:"dev",port:"2222",key:"/Users/dev/my key")
        XCTAssertTrue(p.valid)
        XCTAssertEqual(p.arguments(sftp:false),["-p","2222","-i",p.key,"-o","IdentitiesOnly=yes","--","dev@::1"])
        XCTAssertEqual(p.arguments(sftp:true).last,"dev@[::1]")
        XCTAssertEqual(p.arguments(sftp:true).first,"-P")
        XCTAssertEqual(try JSONDecoder().decode(Profile.self,from:JSONEncoder().encode(p)),p)
    }
}
