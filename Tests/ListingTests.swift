import XCTest
@testable import PairSync

final class ListingTests: XCTestCase {
    func testParsesRsyncListing() throws {
        let output = """
        drwxr-xr-x         416 2026/09/24 17:39:18 .
        -rw-r--r--           0 2026/09/24 17:32:08  lead
        -rw-r--r--           3 2020/01/02 15:30:00 f.txt
        -rw-r--r--           0 2026/09/24 17:32:08 two  spaces.txt
        -rw-------  5000000000 2026/09/24 17:40:21 big.bin
        drwxr-xr-x          64 2026/09/24 17:32:08 .hid
        drwxr-xr-x          64 2026/09/24 17:32:08 sub dir
        lrwxr-xr-x          10 2026/09/24 17:40:21 filelink
        -rw-r--r--           1 2026/09/24 17:40:21 new\\#012line
        -rw-r--r--           1 2026/09/24 17:40:21 back\\#134#123slash
        rsync error: some files/attrs were not transferred (code 23)
        """
        let items = RemoteHost.parseListing(output, in: "/srv")
        XCTAssertEqual(items.map(\.name), [".hid", "sub dir", " lead", "back\\#123slash", "big.bin", "f.txt", "filelink", "new\nline", "two  spaces.txt"])
        let f = try XCTUnwrap(items.first { $0.name == "f.txt" })
        XCTAssertEqual(f.path, "/srv/f.txt")
        XCTAssertEqual(f.size, 3)
        XCTAssertEqual(f.modified, DateComponents(calendar: .current, year: 2020, month: 1, day: 2, hour: 15, minute: 30).date)
        XCTAssertEqual(items.first { $0.name == "big.bin" }?.size, 5_000_000_000)
        XCTAssertEqual(items.filter(\.isDirectory).map(\.name), [".hid", "sub dir"])
        XCTAssertEqual(items.filter(\.isHidden).map(\.name), [".hid"])
    }

    func testParsesRootListing() {
        let items = RemoteHost.parseListing("drwxr-xr-x  64 2026/09/24 17:32:08 etc\n", in: "/")
        XCTAssertEqual(items.map(\.path), ["/etc"])
    }

    func testUnescapeLeavesPlainNamesAlone() {
        XCTAssertEqual(RemoteHost.unescape("café"), "café")
        XCTAssertEqual(RemoteHost.unescape("caf\\#303\\#251"), "café")
        XCTAssertEqual(RemoteHost.unescape("a\\#1"), "a\\#1")
    }

    func testHostNamesThatCouldBeOptionsAreRejected() {
        XCTAssertNil(RemoteHost(""))
        XCTAssertNil(RemoteHost("-oProxyCommand=evil"))
        XCTAssertNil(RemoteHost("user@host extra"))
        XCTAssertEqual(RemoteHost("deploy@example.com")?.name, "deploy@example.com")
        XCTAssertEqual(RemoteHost("myalias")?.name, "myalias")
    }

    func testLocalListingIncludesHiddenAndOpensFolderLinks() async throws {
        let dir = try temporaryDirectory()
        try FileManager.default.createDirectory(atPath: dir + "/folder", withIntermediateDirectories: true)
        try Data("x".utf8).write(to: URL(fileURLWithPath: dir + "/file10.txt"))
        try Data("x".utf8).write(to: URL(fileURLWithPath: dir + "/file9.txt"))
        try Data().write(to: URL(fileURLWithPath: dir + "/.env"))
        try FileManager.default.createSymbolicLink(atPath: dir + "/link", withDestinationPath: dir + "/folder")

        let items = try await listLocal(dir)
        XCTAssertEqual(items.map(\.name), ["folder", "link", ".env", "file9.txt", "file10.txt"])
        XCTAssertEqual(items.filter(\.isHidden).map(\.name), [".env"])
        XCTAssertEqual(items.first { $0.name == "file9.txt" }?.size, 1)
    }

    func testLocalListingReportsErrors() async {
        do {
            _ = try await listLocal("/nonexistent-\(UUID())")
            XCTFail("expected an error")
        } catch {}
    }
}

extension XCTestCase {
    /// A fresh directory, removed when the test ends. Symlinks are resolved (/var → /private/var).
    func temporaryDirectory() throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pairsync-test-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url.resolvingSymlinksInPath().path
    }
}
