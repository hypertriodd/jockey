import XCTest
@testable import Jockey

final class SyncTests: XCTestCase {
    @MainActor
    func testInvalidLocalRecordsPreserveOriginalData() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let host = Profile(address:"dev.example")
        var state = DirectoryState()
        for counter in [UInt64.max, 1] {
            state.records = [counter == 1 ? UUID() : host.id:
                Revision(host,counter:counter,author:state.device)]
            let bytes = try JSONEncoder().encode(state)
            defaults.set(bytes,forKey:"directory.v3")
            let book = HostBook(defaults:defaults)
            XCTAssertTrue(book.failed)
            XCTAssertTrue(book.state.hosts.isEmpty)
            book.edit(host)
            XCTAssertEqual(defaults.data(forKey:"directory.v3"),bytes)
        }
    }

    func testAggregateLimitPreventsWrite() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        for name in ["Cove-a.json","Cove-b.json"] {
            try Data("[]".utf8).write(to:folder.appendingPathComponent(name))
        }
        do {
            _ = try await FolderExchange(byteLimit:3).exchange(folder:folder,state:DirectoryState())
            XCTFail("Expected aggregate limit")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code,.fileReadCorruptFile)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:folder.path).count,2)
    }

    func testTwoMacs() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let exchange = FolderExchange()
        var a = DirectoryState(), b = DirectoryState()
        let host = Profile(address:"dev.example",key:"/private/alice")
        a.edit(host)
        _ = try await exchange.exchange(folder:folder,state:a)
        for file in try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) {
            XCTAssertFalse(try String(contentsOf:file,encoding:.utf8).contains("alice"))
        }
        let initial = try await exchange.exchange(folder:folder,state:b)
        b.merge(initial)
        var copy = try XCTUnwrap(b.hosts.first)
        XCTAssertEqual(copy.key,"")
        copy.favorite = true
        b.edit(copy)
        _ = try await exchange.exchange(folder:folder,state:b)
        let updated = try await exchange.exchange(folder:folder,state:a)
        a.merge(updated)
        XCTAssertEqual(a.hosts.first?.favorite,true)
        XCTAssertEqual(a.hosts.first?.key,host.key)
        a.edit(host,deleted:true)
        _ = try await exchange.exchange(folder:folder,state:a)
        let removed = try await exchange.exchange(folder:folder,state:b)
        b.merge(removed)
        b.merge(initial)
        XCTAssertTrue(b.hosts.isEmpty)
    }
    func testOfflineConflict() {
        var a = DirectoryState(), b = DirectoryState()
        var h = Profile(address:"dev.example")
        a.edit(h)
        h.group = "Work"
        b.edit(h)
        let first = Array(a.records.values), second = Array(b.records.values)
        a.merge(second)
        b.merge(first)
        XCTAssertEqual(a.records,b.records)
    }
}
