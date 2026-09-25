import XCTest
@testable import PairSync

/// Runs against a real ssh server; `Scripts/test-remote.sh` starts a throwaway one.
/// Skipped unless PAIRSYNC_TEST_HOST (and optionally PAIRSYNC_TEST_SSH_CONFIG) are set.
/// The host must be this Mac, since tests create files locally and read them remotely.
final class RemoteTests: XCTestCase {
    private static var configured = false
    private var host: RemoteHost!

    override func setUp() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let name = env["PAIRSYNC_TEST_HOST"] else { throw XCTSkip("set PAIRSYNC_TEST_HOST or run Scripts/test-remote.sh") }
        if let config = env["PAIRSYNC_TEST_SSH_CONFIG"], !Self.configured {
            SSH.extraOptions = ["-F", config]
            Self.configured = true
        }
        host = try XCTUnwrap(RemoteHost(name))
        let home = try await host.connect()
        XCTAssertEqual(home, NSHomeDirectory())
    }

    func testConnectFindsRsync3() throws {
        let rsync = try XCTUnwrap(host.rsyncPath, "no rsync 3 on the test host")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: rsync))
    }

    func testListsLargeFolders() async throws {
        // More than a pipe buffer of output: the old sftp lister hung forever here.
        let dir = try temporaryDirectory()
        for i in 0..<2000 { try Data().write(to: URL(fileURLWithPath: "\(dir)/file-with-a-longish-name-\(i).txt")) }
        let items = try await host.list(dir)
        XCTAssertEqual(items.count, 2000)
    }

    func testListsAndDeletesOddNames() async throws {
        let dir = try temporaryDirectory()
        let names = [" lead", "two  spaces", "q\"uote", "it's", "a[1]", "star*", "café", "new\nline", "back\\slash", "$HOME", ".hidden"]
        for name in names { try Data("x".utf8).write(to: URL(fileURLWithPath: "\(dir)/\(name)")) }
        try FileManager.default.createDirectory(atPath: dir + "/sub dir", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: dir + "/link", withDestinationPath: dir + "/sub dir")

        let items = try await host.list(dir)
        XCTAssertEqual(Set(items.map(\.name)), Set(names + ["sub dir", "link"]))
        XCTAssertEqual(Set(items.filter(\.isDirectory).map(\.name)), ["sub dir", "link"])
        XCTAssertEqual(items.first { $0.name == "café" }?.path, dir + "/café")

        for name in ["it's", "new\nline", "$HOME", "sub dir"] {
            try await host.remove(dir + "/" + name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/" + name), name)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: NSHomeDirectory()), "quoting kept rm away from $HOME")
    }

    func testWildcardNamesDoNotMatchSiblings() async throws {
        let root = try temporaryDirectory()
        let fm = FileManager.default
        for dir in ["x[1]", "x1", "star*", "starfish"] { try fm.createDirectory(atPath: "\(root)/r/\(dir)", withIntermediateDirectories: true) }
        try Data().write(to: URL(fileURLWithPath: root + "/r/x1/in-x1"))
        try Data().write(to: URL(fileURLWithPath: root + "/r/starfish/fish"))

        let listed = try await host.list(root + "/r/x[1]")
        XCTAssertEqual(listed.map(\.name), [], "listed x1 instead")

        let manager = await SyncManager()
        func sync(_ args: [String]) async -> Bool {
            await withCheckedContinuation { done in
                Task { @MainActor in manager.run(args, title: "test") { done.resume(returning: $0) } }
            }
        }
        try fm.createDirectory(atPath: root + "/local", withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: root + "/local/new"))
        let push = try rsyncArguments(mode: .force, from: SyncEndpoint(dir: root + "/local"), items: [],
                                      to: SyncEndpoint(host: host, dir: root + "/r/x[1]"))
        let pushed = await sync(push)
        XCTAssertTrue(pushed)
        XCTAssertTrue(fm.fileExists(atPath: root + "/r/x[1]/new"))
        XCTAssertTrue(fm.fileExists(atPath: root + "/r/x1/in-x1"), "Force deleted from a sibling")

        let pull = try rsyncArguments(mode: .slurp, from: SyncEndpoint(host: host, dir: root + "/r"),
                                      items: [root + "/r/star*"], to: SyncEndpoint(dir: root + "/back"))
        let pulled = await sync(pull)
        XCTAssertTrue(pulled)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root + "/back"), ["star*"])
    }

    func testMissingFolderReportsTheReason() async throws {
        do {
            _ = try await host.list("/nonexistent-\(UUID())")
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("No such file"), error.localizedDescription)
        }
    }

    func testUnknownHostFailsWithSSHMessage() async {
        var bad = RemoteHost("nosuchhost.invalid")!
        do {
            _ = try await bad.connect()
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("nosuchhost.invalid"), error.localizedDescription)
        }
    }

    @MainActor
    func testSyncsBothWaysOverSSH() async throws {
        let root = try temporaryDirectory()
        let fm = FileManager.default
        try fm.createDirectory(atPath: root + "/local/sub dir", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: root + "/remote/stale", withIntermediateDirectories: true)
        try Data("hi".utf8).write(to: URL(fileURLWithPath: root + "/local/sub dir/café's.txt"))

        let manager = SyncManager()
        func sync(_ args: [String]) async -> Bool {
            var ok = false
            manager.run(args, title: "test") { ok = $0 }
            while manager.isSyncing { try? await Task.sleep(for: .milliseconds(20)) }
            return ok
        }
        let push = try rsyncArguments(mode: .force, from: SyncEndpoint(dir: root + "/local"), items: [],
                                      to: SyncEndpoint(host: host, dir: root + "/remote"))
        let pushed = await sync(push)
        XCTAssertTrue(pushed, manager.logs.map(\.message).joined(separator: "\n"))
        XCTAssertTrue(fm.fileExists(atPath: root + "/remote/sub dir/café's.txt"))
        XCTAssertFalse(fm.fileExists(atPath: root + "/remote/stale"))

        let pull = try rsyncArguments(mode: .slurp, from: SyncEndpoint(host: host, dir: root + "/remote"),
                                      items: [root + "/remote/sub dir"], to: SyncEndpoint(dir: root + "/back"))
        let pulled = await sync(pull)
        XCTAssertTrue(pulled, manager.logs.map(\.message).joined(separator: "\n"))
        XCTAssertTrue(fm.fileExists(atPath: root + "/back/sub dir/café's.txt"))
    }
}
