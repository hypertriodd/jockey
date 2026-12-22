import XCTest
@testable import Jockey

final class FileBrowserTests: XCTestCase {
    func testListingReadsNamesAfterTheFolderPrefix() {
        let out = """
        sftp> ls -lna /srv/a\\ b
        drwxr-xr-x    ? 1000     1000         4096 Dec 22 02:26 /srv/a b/.
        drwxr-xr-x    ? 1000     1000         4096 Dec 22 02:26 /srv/a b/..
        -rw-r--r--    ? 1000     1000            2 Jan  1  2023 /srv/a b/x y.txt
        drwxr-xr-x    ? 1000     1000         4096 Dec 22 02:26 /srv/a b/sub
        lrwxrwxrwx    ? 1000     1000            3 Dec 22 02:26 /srv/a b/link
        """
        let entries = SFTPBatch.listing(out,folder:"/srv/a b")
        XCTAssertEqual(entries.map(\.name),["x y.txt","sub","link"])
        XCTAssertEqual(entries.map(\.kind),[.file,.folder,.link])
        XCTAssertEqual(entries[0].size,2)
        XCTAssertTrue(SFTPBatch.isFolder(out,folder:"/srv/a b"))
        XCTAssertFalse(SFTPBatch.isFolder("-rw-r--r--    ? 1 1 2 Jan  1  2023 /srv/f",folder:"/srv/f"))
    }
    func testEscapingKeepsWildcardsLiteral() {
        XCTAssertEqual(SFTPBatch.encode(.pattern("/a b/s*[1]?")),"/a\\ b/s\\*\\[1\\]\\?")
        XCTAssertEqual(SFTPBatch.encode(.literal("/q\"x\\y*")),"\"/q\\\"x\\\\y*\"")
        XCTAssertNil(SFTPBatch.encode(.pattern("-rf")))
        XCTAssertNil(SFTPBatch.encode(.literal("/a\nb")))
    }
    func testPaths() {
        XCTAssertEqual(FilePath.normalized("/a//b/../c/."),"/a/c")
        XCTAssertEqual(FilePath.normalized("/.."),"/")
        XCTAssertNil(FilePath.normalized("a/b"))
        XCTAssertEqual(FilePath.parent("/a"),"/")
        XCTAssertEqual(FilePath.join("/","x"),"/x")
        XCTAssertFalse(FilePath.validName("a/b"))
        XCTAssertFalse(FilePath.validName(".."))
    }
    func testRoundTripThroughLocalSFTPServer() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath:root) }
        let remote = root + "/remote", local = root + "/local"
        try FileManager.default.createDirectory(atPath:remote + "/sub dir",withIntermediateDirectories:true)
        try FileManager.default.createDirectory(atPath:local,withIntermediateDirectories:true)
        for name in ["star*","starX","a b"] { try Data(name.utf8).write(to:URL(fileURLWithPath:remote + "/" + name)) }
        let sftp = SFTPClient(arguments:["-D","/usr/libexec/sftp-server"])
        let r = await sftp.run([SFTPBatch.download(remote + "/star*",into:local)!,SFTPBatch.download(remote + "/sub dir",into:local)!])
        XCTAssertTrue(r.ok,r.error)
        XCTAssertEqual(try LocalFiles.list(local).map(\.name).sorted(),["star*","sub dir"])
        let ls = await sftp.run([SFTPBatch.list(remote)!])
        XCTAssertEqual(Set(SFTPBatch.listing(ls.output,folder:remote).map(\.name)),["star*","starX","a b","sub dir"])
    }
}

@MainActor
final class FileBrowserMessageTests: XCTestCase {
    func testPermissionDeniedIsExplained() {
        let text = FileBrowser.explain("dest open \"/srv/x\": Permission denied",login:"penjaga")
        XCTAssertTrue(text.contains("penjaga") && text.contains("can't write there"))
        XCTAssertEqual(FileBrowser.explain("No such file",login:"a"),"No such file")
    }
}

final class SyncLocationTests: XCTestCase {
    func testProviderLabels() {
        XCTAssertEqual(SyncLocation.label("OneDrive-Company"),"OneDrive · Company")
        XCTAssertEqual(SyncLocation.label("GoogleDrive-me@x.com"),"Google Drive · me@x.com")
        XCTAssertEqual(SyncLocation.label("Dropbox"),"Dropbox")
    }
}

final class AIModelTests: XCTestCase {
    func testModelNames() {
        XCTAssertEqual(AIProvider.validModel(" gpt-5-mini "),"gpt-5-mini")
        XCTAssertNotNil(AIProvider.validModel("models/gemini-2.5:latest"))
        XCTAssertNil(AIProvider.validModel("a b"))
        XCTAssertNil(AIProvider.validModel(""))
    }
}
