import XCTest
@testable import PairSync

final class SyncArgumentTests: XCTestCase {
    private func local(_ dir: String) -> SyncEndpoint { SyncEndpoint(host: nil, dir: dir) }
    private func remote(_ dir: String, rsync: String? = "/opt/homebrew/bin/rsync") -> SyncEndpoint {
        var host = RemoteHost("me@server")!
        host.rsyncPath = rsync
        return SyncEndpoint(host: host, dir: dir)
    }

    func testWholeFolderCopiesContents() throws {
        let args = try rsyncArguments(mode: .force, from: local("/a/src"), items: [], to: local("/b/dst"))
        XCTAssertEqual(args, SyncMode.force.rsyncFlags + ["/a/src/", "/b/dst/"])
    }

    func testSelectedItemsCopyTheItemsThemselves() throws {
        let args = try rsyncArguments(mode: .slurp, from: local("/a"), items: ["/a/x", "/a/y z"], to: local("/b/"))
        XCTAssertEqual(args, SyncMode.slurp.rsyncFlags + ["/a/x", "/a/y z", "/b/"])
    }

    func testRemoteSideUsesSharedSSHOptionsAndDetectedRsync() throws {
        let args = try rsyncArguments(mode: .slurp, from: remote("/srv/app"), items: ["/srv/app/log"], to: local("/tmp"), dryRun: true)
        XCTAssertEqual(args, SyncMode.slurp.rsyncFlags + ["--dry-run", "-e", SSH.rsh, "--rsync-path=/opt/homebrew/bin/rsync",
                                                          "me@server:/srv/app/log", "/tmp/"])
        let noRsync = try rsyncArguments(mode: .force, from: local("/a"), items: [], to: remote("/", rsync: nil))
        XCTAssertEqual(noRsync.suffix(2), ["/a/", "me@server:/"])
        XCTAssertFalse(noRsync.contains { $0.hasPrefix("--rsync-path") })
    }

    func testRemoteWildcardsAreEscaped() {
        let host = RemoteHost("me@server")!
        XCTAssertEqual(host.rsyncPath("/srv/a b/c\\d"), "me@server:/srv/a b/c\\d", "no wildcard: backslash is literal")
        XCTAssertEqual(host.rsyncPath("/srv/x[1]/star*?\\"), "me@server:/srv/x\\[1\\]/star\\*\\?\\\\")
    }

    func testRemoteToRemoteIsRefused() {
        XCTAssertThrowsError(try rsyncArguments(mode: .slurp, from: remote("/a"), items: [], to: remote("/b")))
    }

    func testOverlappingLocalFoldersAreRefused() throws {
        // Into itself, for either mode.
        XCTAssertThrowsError(try rsyncArguments(mode: .slurp, from: local("/p"), items: [], to: local("/p")))
        XCTAssertThrowsError(try rsyncArguments(mode: .slurp, from: local("/p"), items: [], to: local("/p/backup")))
        XCTAssertThrowsError(try rsyncArguments(mode: .force, from: local("/"), items: [], to: local("/p")))
        // Force into a parent would delete the source; Slurp just copies.
        XCTAssertThrowsError(try rsyncArguments(mode: .force, from: local("/p/sub"), items: [], to: local("/p")))
        XCTAssertNoThrow(try rsyncArguments(mode: .slurp, from: local("/p/sub"), items: [], to: local("/p")))
        // Selections: same folder, or a folder into itself.
        XCTAssertThrowsError(try rsyncArguments(mode: .slurp, from: local("/p"), items: ["/p/a"], to: local("/p/")))
        XCTAssertThrowsError(try rsyncArguments(mode: .slurp, from: local("/p"), items: ["/p/a"], to: local("/p/a/deep")))
        XCTAssertNoThrow(try rsyncArguments(mode: .force, from: local("/p/sub"), items: ["/p/sub/a"], to: local("/p")))
        // Force of /p/sub/sub into /p would land on /p/sub, the source, and --delete would empty it.
        XCTAssertThrowsError(try rsyncArguments(mode: .force, from: local("/p/sub"), items: ["/p/sub/sub"], to: local("/p")))
        XCTAssertThrowsError(try rsyncArguments(mode: .force, from: local("/p/sub/deep"), items: ["/p/sub/deep/sub"], to: local("/p")))
        XCTAssertNoThrow(try rsyncArguments(mode: .slurp, from: local("/p/sub"), items: ["/p/sub/sub"], to: local("/p")))
        XCTAssertNoThrow(try rsyncArguments(mode: .force, from: local("/p/ab"), items: [], to: local("/p/a")))
    }

    func testOverlapCheckSeesThroughSymlinks() throws {
        let dir = try temporaryDirectory()
        try FileManager.default.createDirectory(atPath: dir + "/real/inner", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: dir + "/alias", withDestinationPath: dir + "/real")
        XCTAssertThrowsError(try rsyncArguments(mode: .force, from: local(dir + "/alias/inner"), items: [], to: local(dir + "/real")))
    }
}

@MainActor
final class SyncManagerTests: XCTestCase {
    /// Runs a sync the way the app does and waits for it to finish.
    private func sync(_ manager: SyncManager, _ arguments: [String]) async -> Bool {
        var succeeded = false
        manager.run(arguments, title: "test") { succeeded = $0 }
        while manager.isSyncing { try? await Task.sleep(for: .milliseconds(20)) }
        return succeeded
    }

    func testForceMirrorsAndDeletesExtras() async throws {
        try XCTSkipIf(rsyncTool == "/usr/bin/rsync", "needs rsync 3 (brew install rsync)")
        let root = try temporaryDirectory()
        let fm = FileManager.default
        try fm.createDirectory(atPath: root + "/src/sub", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: root + "/dst/stale", withIntermediateDirectories: true)
        try Data("new".utf8).write(to: URL(fileURLWithPath: root + "/src/sub/café.txt"))
        try Data("old".utf8).write(to: URL(fileURLWithPath: root + "/dst/stale/x"))

        let manager = SyncManager()
        let args = try rsyncArguments(mode: .force, from: SyncEndpoint(dir: root + "/src"), items: [], to: SyncEndpoint(dir: root + "/dst"))
        let ok = await sync(manager, args)
        XCTAssertTrue(ok, manager.logs.map(\.message).joined(separator: "\n"))
        XCTAssertTrue(fm.fileExists(atPath: root + "/dst/sub/café.txt"))
        XCTAssertFalse(fm.fileExists(atPath: root + "/dst/stale"))
        XCTAssertTrue(manager.logs.contains { $0.message == "sub/café.txt" }, "non-ASCII output survives")
        XCTAssertTrue(manager.logs.contains { $0.message == "deleting stale/" })
        XCTAssertEqual(manager.logs.last?.message, "✓ Sync completed successfully", "exit is reported after all output")
    }

    func testDryRunChangesNothing() async throws {
        try XCTSkipIf(rsyncTool == "/usr/bin/rsync", "needs rsync 3 (brew install rsync)")
        let root = try temporaryDirectory()
        try FileManager.default.createDirectory(atPath: root + "/src", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: root + "/dst", withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: root + "/src/a"))
        try Data().write(to: URL(fileURLWithPath: root + "/dst/b"))
        let args = try rsyncArguments(mode: .force, from: SyncEndpoint(dir: root + "/src"), items: [],
                                      to: SyncEndpoint(dir: root + "/dst"), dryRun: true)
        let ok = await sync(SyncManager(), args)
        XCTAssertTrue(ok)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root + "/dst"), ["b"])
    }

    func testPartialTransferIsAWarningNotAFailure() async throws {
        try XCTSkipIf(rsyncTool == "/usr/bin/rsync", "needs rsync 3 (brew install rsync)")
        let root = try temporaryDirectory()
        try FileManager.default.createDirectory(atPath: root + "/src", withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: root + "/src/ok"))
        try Data().write(to: URL(fileURLWithPath: root + "/src/locked"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: root + "/src/locked")
        let manager = SyncManager()
        let args = try rsyncArguments(mode: .slurp, from: SyncEndpoint(dir: root + "/src"), items: [], to: SyncEndpoint(dir: root + "/dst"))
        let ok = await sync(manager, args)
        XCTAssertFalse(ok)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/dst/ok"))
        XCTAssertTrue(manager.logs.last?.message.hasPrefix("⚠ Sync finished, but some files were not transferred (exit: 23)") == true)
    }

    func testFailureAndLargeOutput() async throws {
        let manager = SyncManager()
        let ok = await sync(manager, ["--no-such-option"])
        XCTAssertFalse(ok)
        XCTAssertTrue(manager.logs.last?.message.hasPrefix("✗ Sync failed") == true)

        // More output than a pipe holds must stream without stalling.
        try XCTSkipIf(rsyncTool == "/usr/bin/rsync", "needs rsync 3 (brew install rsync)")
        let root = try temporaryDirectory()
        try FileManager.default.createDirectory(atPath: root + "/src", withIntermediateDirectories: true)
        for i in 0..<3000 { try Data().write(to: URL(fileURLWithPath: root + "/src/a-fairly-long-file-name-\(i)")) }
        let args = try rsyncArguments(mode: .slurp, from: SyncEndpoint(dir: root + "/src"), items: [], to: SyncEndpoint(dir: root + "/dst"))
        let copied = await sync(manager, args)
        XCTAssertTrue(copied)
        XCTAssertEqual(manager.logs.filter { $0.message.hasPrefix("a-fairly-long-file-name-") }.count, 3000)
    }
}
