import XCTest
@testable import PairSync

@MainActor
final class ListingTests: XCTestCase {
    func testBatchListingRequiresCompleteUnambiguousRecords() throws {
        let one = "f 5000000000 100\0 line\nbreak\0"
        let items = try RemoteHost.parseBatchListing(one + "d 0 200\0.hidden\0" + "2", in: "/")
        XCTAssertEqual(items.map(\.path), ["/.hidden", "/ line\nbreak"])
        XCTAssertTrue(items[0].isHidden && items[0].isDirectory)
        XCTAssertEqual(items[1].modified, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(items[1].size, 5_000_000_000)
        XCTAssertTrue(try RemoteHost.parseBatchListing("0", in: "/").isEmpty)
        for invalid in ["", one, one + "2", one + one + "2", "f 1 0\0../x\0" + "1",
                        "d -1 0\0a\0" + "1", "x 0 0\0a\0" + "1", "f 1 0\0a\0d 2 1\0b"] {
            XCTAssertThrowsError(try RemoteHost.parseBatchListing(invalid, in: "/"))
        }
    }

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
        """
        let items = try RemoteHost.parseListing(output, in: "/srv")
        XCTAssertEqual(items.map(\.name), [".hid", "sub dir", " lead", "back\\#123slash", "big.bin", "f.txt", "filelink", "new\nline", "two  spaces.txt"])
        let f = try XCTUnwrap(items.first { $0.name == "f.txt" })
        XCTAssertEqual(f.path, "/srv/f.txt")
        XCTAssertEqual(f.size, 3)
        XCTAssertEqual(f.modified, DateComponents(calendar: .current, year: 2020, month: 1, day: 2, hour: 15, minute: 30).date)
        XCTAssertEqual(items.first { $0.name == "big.bin" }?.size, 5_000_000_000)
        XCTAssertEqual(items.filter(\.isDirectory).map(\.name), [".hid", "sub dir"])
        XCTAssertEqual(items.filter(\.isHidden).map(\.name), [".hid"])
    }

    func testParsesRootListing() throws {
        let items = try RemoteHost.parseListing("drwxr-xr-x  64 2026/09/24 17:32:08 etc\n", in: "/")
        XCTAssertEqual(items.map(\.path), ["/etc"])
    }

    func testUnescapeLeavesPlainNamesAlone() throws {
        XCTAssertEqual(try rsyncName("café"), "café")
        XCTAssertEqual(try rsyncName("caf\\#303\\#251"), "café")
        XCTAssertEqual(try rsyncName("a\\#1"), "a\\#1")
    }

    func testDisplayKeepsPathsDistinctAndOnOneLine() {
        XCTAssertEqual("café 👨‍👩‍👧".displayPath, "café 👨‍👩‍👧")
        XCTAssertEqual("a\nb\tc\rd".displayPath, #"a\nb\tc\rd"#)
        XCTAssertEqual("report\u{202e}txt".displayPath, #"report\u{202e}txt"#)
        XCTAssertNotEqual("a\nb".displayPath, "a\\nb".displayPath)
    }

    func testCompactSizesPreserveExactByteCounts() {
        XCTAssertEqual(Int64(0).formattedFileSize, "0B")
        XCTAssertEqual(Int64(0).exactFileSize, "0 bytes")
        XCTAssertEqual(Int64(1).exactFileSize, "1 byte")
        XCTAssertEqual(Int64(931_123_456).formattedFileSize, "931MB")
        XCTAssertEqual(Int64(931_123_456).exactFileSize, 931_123_456.formatted() + " bytes")
    }

    func testAmbiguousAndInvalidEntriesFailClosed() {
        let row = "-rw-r--r--  3 2026/09/24 17:32:08 "
        for name in ["..", "/etc", "sub/file", "new\\#000line", "\\#377"] {
            XCTAssertThrowsError(try RemoteHost.parseListing(row + name, in: "/srv"), name)
        }
        XCTAssertThrowsError(try RemoteHost.parseListing(row + "same\n" + row + "same", in: "/srv"))
        XCTAssertThrowsError(try RemoteHost.parseListing("unrecognized output", in: "/srv"))
    }

    func testHostNamesThatCouldBeOptionsAreRejected() {
        for badName in ["", "-host", "host:123", "me@-host", "user@a@b", "host/sub", "host\n"] {
            XCTAssertNil(RemoteHost(badName))
        }
        XCTAssertNil(RemoteHost("-oProxyCommand=evil"))
        XCTAssertNil(RemoteHost("user@host extra"))
        XCTAssertEqual(RemoteHost("deploy@example.com")?.name, "deploy@example.com")
        XCTAssertEqual(RemoteHost("myalias")?.name, "myalias")
    }

    func testLocalRetryOnlyForUnresolvedShortHost() {
        func lookup(_ host: String, failed: String? = nil) -> String? {
            let name = failed ?? String(host.split(separator: "@").last!)
            let diagnostic = "ssh: Could not resolve hostname \(name): Name or service not known\r\n"
            return SSHConnectionIssue(host: host, diagnostic: diagnostic)?.localRetryName
        }
        XCTAssertEqual(lookup("dude"), "dude.local")
        XCTAssertEqual(lookup("alex.s@Pop-2", failed: "pop-2"), "alex.s@Pop-2.local")
        for host in ["dude.local", "studio.example", "host.", "169.254.1.2", "localhost", "127", "user@a.local"] {
            XCTAssertNil(lookup(host), host)
        }
        XCTAssertNil(lookup("studio", failed: "jump"))
        XCTAssertNil(lookup("studio", failed: "real.example"))
        let warning = "ssh: Could not resolve hostname studio: Name or service not known\nHost key verification failed."
        XCTAssertNil(SSHConnectionIssue(host: "studio", diagnostic: warning)?.localRetryName)
    }

    func testSSHIssuesOfferGuidanceAndPreserveTheDiagnostic() throws {
        let cases: [(String, SSHConnectionIssue.Reason, String)] = [
            ("ssh: Could not resolve hostname laptop: nodename nor servname provided, or not known", .name, "Sharing"),
            ("Host key verification failed.", .unknownKey, "fingerprint"),
            ("WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!\nHost key verification failed.", .changedKey, "Stop"),
            ("WARNING: REVOKED HOST KEY DETECTED!", .changedKey, "Stop"),
            ("alex@laptop: Permission denied (publickey).", .login, "username"),
            ("ssh: connect to host laptop port 22: Connection refused", .refused, "Remote Login"),
            ("ssh: connect to host laptop port 22: Operation timed out", .unreachable, "network"),
            ("Connection reset by peer", .disconnected, "destination"),
            ("Bad configuration option", .other, "Terminal")
        ]
        for (message, reason, hint) in cases {
            let result = ToolResult(status: 255, out: "", err: message + "\n")
            XCTAssertThrowsError(try result.sshOutput(for: "laptop", connecting: true)) { error in
                let issue = error as? SSHConnectionIssue
                XCTAssertEqual(issue?.reason, reason, message)
                XCTAssertEqual(issue?.localRetryName, reason == .name ? "laptop.local" : nil, message)
                XCTAssertEqual(issue?.detail, message)
                XCTAssertTrue(error.localizedDescription.contains(hint))
                XCTAssertTrue(error.localizedDescription.contains("laptop"))
            }
        }
        for diagnostic in ["stat: report: Permission denied", "rsync: opendir failed: Permission denied (13)"] {
            let denied = ToolResult(status: 1, out: "", err: diagnostic)
            XCTAssertThrowsError(try denied.sshOutput(for: "laptop")) { error in
                XCTAssertTrue(error is UserError)
                XCTAssertEqual(error.localizedDescription, diagnostic)
            }
        }
        let success = ToolResult(status: 0, out: "listing", err: "Connection closed by peer")
        XCTAssertEqual(try success.sshOutput(for: "laptop"), "listing")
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
