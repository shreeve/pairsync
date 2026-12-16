import XCTest
@testable import PairSync

/// The usual suite runs against our private loopback fixture. Opt in to a
/// second Mac with PAIRSYNC_TEST_PEER=host swift test --filter PeerTests.
/// Never accept a test directory from the environment.
@MainActor
final class PeerTests: XCTestCase {
    private func sparseRoundTrip(_ host: RemoteHost, remote: String, server: [String]) async throws {
        let root = try temporaryDirectory()
        try createFolder(root + "/out")
        try createFolder(root + "/in")
        _ = try await Command("/usr/bin/ssh", server + ["mkdir -m 700 \(remote)"]).run().output()
        let bytes = try makeSparseFile(root + "/out/test.db", length: 64 * 1024 * 1024, seed: 0x21)
        let peer = SyncEndpoint(host: host, dir: remote)
        let push = try SyncPlan(from: .init(dir: root + "/out"), to: peer, mode: .update, scope: .folder)
        let preview = try await push.preview()
        XCTAssertEqual(preview.transferBytes, Int64(bytes.count))
        try await apply(preview)
        let stat = #"if [ "$(uname)" = Darwin ]; then stat -f %b \#(remote)/test.db; else stat -c %b \#(remote)/test.db; fi"#
        let count = try await Command("/usr/bin/ssh", server + [stat]).run().output()
        let blocks = try XCTUnwrap(Int64(count.trimmingCharacters(in: .whitespacesAndNewlines)))
        XCTAssertLessThan(blocks * 512, Int64(bytes.count / 8))
        let pull = try SyncPlan(from: peer, to: .init(dir: root + "/in"), mode: .mirror, scope: .selection(["test.db"]))
        try await apply(pull.preview())
        try assertSparseCopy(root + "/in/test.db", bytes: bytes)
    }

    func testRoundTrip() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let name = env["PAIRSYNC_TEST_HOST"] ?? env["PAIRSYNC_TEST_PEER"] else {
            throw XCTSkip("Run Scripts/test-remote.sh or set PAIRSYNC_TEST_PEER for a second Mac.")
        }
        let ssh = SSH(config: env["PAIRSYNC_TEST_SSH_CONFIG"])
        var host = try XCTUnwrap(RemoteHost(name, ssh: ssh))
        _ = try await host.connect()
        let remoteRoot = "/tmp/pairsync-peer-\(UUID())"
        let options = host.ssh.options + [name]
        if env["PAIRSYNC_TEST_THUNDERBOLT"] == "1" {
            let route = try XCTUnwrap(host.ssh.thunderbolt, "Expected automatic Thunderbolt selection")
            let actual = try await Command("/usr/bin/ssh", options + [#"printf '%s' "$SSH_CONNECTION""#]).run().output()
            let addresses = actual.split(separator: " ").map(String.init)
            XCTAssertEqual(addresses.first, route.local)
            XCTAssertEqual(addresses.dropFirst(2).first, route.peer)
            XCTAssertEqual(host.name, name)
        }
        _ = try await Command("/usr/bin/ssh", options + ["mkdir -m 700 \(remoteRoot)"]).run().output()
        addTeardownBlock {
            _ = try await Command("/usr/bin/ssh", options + ["rm -r \(remoteRoot)"]).run().output()
        }

        // Only exercise Apple's fallback when the peer also has a modern rsync.
        let servers: [RsyncBinary?] = host.rsync == nil ? [nil] : [host.rsync, .system]
        for (index, server) in servers.enumerated() {
            host.rsync = server
            try await sparseRoundTrip(host, remote: remoteRoot + "/sparse-\(index)", server: options)
            let dir = remoteRoot + "/run-\(index)"
            _ = try await Command("/usr/bin/ssh", options + [
                "mkdir -p \(dir)/folder \(dir)/conflict && chmod 700 \(dir) && touch \(dir)/keep \(dir)/folder/.stale \(dir)/conflict/old"
            ]).run().output()
            let root = try temporaryDirectory()
            try createFolder(root + "/src/folder")
            try createFolder(root + "/back")
            let payload = String(repeating: "café\n", count: 2048)
            let names = ["folder", "conflict", "#file", "a[1]", ";semi", " leading", "it's", "line\nbreak", "café"]
            try write(root + "/src/excluded")
            try write(root + "/src/folder/.hidden", payload)
            for name in names.dropFirst() { try write(root + "/src/" + name, name) }

            let source = SyncEndpoint(dir: root + "/src")
            let peer = SyncEndpoint(host: host, dir: dir)
            // As in a pane, use the filesystem's exact spelling. Creating a
            // URL can decompose accents while a literal manifest preserves them.
            let selected = try await listLocal(source.dir).map(\.name).filter { names.contains($0) }
            let push = try SyncPlan(from: source, to: peer, mode: .mirror, scope: .selection(selected))
            let preview = try await push.preview()
            XCTAssertEqual(preview.replacements, 1)
            XCTAssertEqual(preview.deletions, 2)
            let before = try await host.list(dir)
            XCTAssertEqual(Set(before.map(\.name)), ["keep", "conflict", "folder"])
            _ = try await Command("/usr/bin/ssh", options + ["echo updated > \(dir)/conflict/old"]).run().output()
            await assertStale(preview)
            let recovery = RecoveryStore(root: URL(fileURLWithPath: root + "/recovery"))
            let reviewed = try await push.preview()
            let point = try await transfer(reviewed, store: recovery)
            XCTAssertEqual(try String(contentsOfFile: recovery.archive(point).dir + "/conflict/old",
                                      encoding: .utf8), "updated\n")
            let after = try await host.list(dir)
            XCTAssertEqual(Set(after.map(\.name)), Set(names + ["keep"]))
            let nested = try await host.list(dir + "/folder")
            XCTAssertEqual(nested.map(\.name), [".hidden"])

            let destination = SyncEndpoint(dir: root + "/back")
            try write(destination.dir + "/unrelated")
            try write(destination.dir + "/#file", "previous local document")
            let returned = after.map(\.name).filter { names.contains($0) }
            let pull = try SyncPlan(from: peer, to: destination, mode: .update, scope: .selection(returned), checksum: true)
            let localStore = RecoveryStore(root: URL(fileURLWithPath: root + "/local-recovery"))
            _ = try await transfer(pull.preview(), store: localStore)
            let received = try FileManager.default.contentsOfDirectory(atPath: destination.dir)
            XCTAssertEqual(Set(received), Set(names + ["unrelated"]))
            for name in names.dropFirst() {
                XCTAssertEqual(try String(contentsOfFile: destination.dir + "/" + name, encoding: .utf8), name)
            }
            XCTAssertEqual(try String(contentsOfFile: destination.dir + "/folder/.hidden", encoding: .utf8), payload)
            let (localRecord, localUndo) = try await localStore.undoPreview(using: [])
            _ = try await transfer(localUndo, store: localStore, undoing: localRecord)
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: destination.dir)), ["unrelated", "#file"])
            XCTAssertEqual(try String(contentsOfFile: destination.dir + "/#file", encoding: .utf8), "previous local document")

            // Undo reuses the connected host. It must not initiate a login
            // based on a name in a saved receipt.
            do {
                _ = try await recovery.undoPreview(using: [])
                XCTFail("Used a disconnected recovery host")
            } catch { XCTAssertTrue(error.localizedDescription.contains("Connect")) }
            _ = try await Command("/usr/bin/ssh", options + ["chmod 750 \(dir)"]).run().output()
            do {
                _ = try await recovery.undoPreview(using: [host])
                XCTFail("Allowed undo to reset changed access on a remote folder")
            } catch { XCTAssertTrue(error.localizedDescription.contains("changed")) }
            _ = try await Command("/usr/bin/ssh", options + ["chmod 700 \(dir) && touch \(dir)/later"]).run().output()
            let (original, undo) = try await recovery.undoPreview(using: [host])
            _ = try await transfer(undo, store: recovery, undoing: original)
            let restored = try await host.list(dir)
            XCTAssertEqual(Set(restored.map(\.name)), ["keep", "conflict", "folder", "later"])
            let old = try await Command("/usr/bin/ssh", options + ["cat \(dir)/conflict/old"]).run().output()
            XCTAssertEqual(old, "updated\n")
            let previous = try await host.list(dir + "/folder")
            XCTAssertEqual(previous.map(\.name), [".stale"])

            let stale = try SyncPlan(from: source, to: peer, mode: .mirror, scope: .folder)
            let approved = try await stale.preview().verifiedCommand()
            _ = try await Command("/usr/bin/ssh", options + [
                "mv \(dir) \(dir)-previous && mkdir \(dir) && touch \(dir)/protected"
            ]).run().output()
            let blocked = try await approved.run()
            XCTAssertNotEqual(blocked.status, 0)
            XCTAssertTrue(blocked.err.contains("Remote folder changed"), blocked.err)
            let replacement = try await host.list(dir)
            XCTAssertEqual(replacement.map(\.name), ["protected"])
        }
    }
}
