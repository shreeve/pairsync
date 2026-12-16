import XCTest
@testable import PairSync

@MainActor
final class WhiskPeerTests: XCTestCase {
    func testWhiskRequiresVerifiedBridge() async throws {
        let host = try XCTUnwrap(RemoteHost("studio"))
        let result = await WhiskTransfer.available("/usr/bin/false", host: host)
        XCTAssertNil(result)
    }

    func testWhiskAndSFTP() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let name = env["PAIRSYNC_TEST_PEER"], let binary = env["PAIRSYNC_TEST_WHISK"] else {
            throw XCTSkip("Provide PAIRSYNC_TEST_PEER and PAIRSYNC_TEST_WHISK for a disposable two-Mac test.")
        }
        var host = try XCTUnwrap(RemoteHost(name))
        _ = try await host.connect()
        let available = await WhiskTransfer.available(binary, host:host)
        _ = try XCTUnwrap(available, "Need a verified Thunderbolt login and matching Whisk")
        let local = try temporaryDirectory()
        let remote = "/private/tmp/pairsync-whisk-" + UUID().uuidString
        _ = try await host.shell("mkdir -m 700 " + remote)
        let peer = host
        addTeardownBlock { _ = try await peer.shell("find " + remote + " -depth -delete") }
        let src = local + "/source"
        try createFolder(src)
        let random = try FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/urandom"))
        let block = try XCTUnwrap(random.read(upToCount: 1 << 20))
        try random.close()
        XCTAssertEqual(block.count, 1 << 20)
        let size: Int64 = 256 << 20
        let path = src + "/payload"
        _ = FileManager.default.createFile(atPath:path,contents:nil)
        let file = try FileHandle(forWritingTo:URL(fileURLWithPath:path))
        for _ in 0..<256 { try file.write(contentsOf:block) }
        try file.close()
        try write(src + "/small", "test")
        for run in 0..<3 {
            for useWhisk in (run == 1 ? [false,true] : [true,false]) {
                let key = "\(run)-\(useWhisk)"
                let folder = remote + "/" + key
                _ = try await host.shell("mkdir -m 700 " + folder)
                let back = local + "/" + key
                try createFolder(back)
                let endpoint = SyncEndpoint(host:host,dir:folder)
                for push in [true,false] {
                    let plan = try SyncPlan(from:push ? .init(dir:src) : endpoint,
                                            to:push ? endpoint : .init(dir:back),mode:.update,scope:.folder)
                    let store = RecoveryStore(root: URL(fileURLWithPath:local + "/store-\(key)-\(push)"))
                    let preview = try await store.preview(plan)
                    let prepared = try await store.prepare(preview)
                    let start = ContinuousClock.now
                    let result = try await prepared.runTransfer(accelerated:true,whisk:useWhisk ? binary : nil,
                        willApply: { _, bytes in
                            guard bytes == size else { throw UserError("Expected accelerated staging, received \(bytes)") }
                        }, notice: { message in
                            if message.hasPrefix("Staging ") {
                                XCTAssertEqual(message.contains("with Whisk"), useWhisk, message)
                            }
                            print(message)
                        })
                    _ = try result.output()
                    let seconds = (ContinuousClock.now - start) / .seconds(1)
                    try await prepared.finish()
                    XCTAssertTrue(store.hasLatest)
                    print("BENCH \(key) \(push ? "push" : "pull") \(seconds) seconds before final checksum")
                }
                for item in ["payload","small"] {
                    XCTAssertTrue(FileManager.default.contentsEqual(atPath:src + "/" + item, andPath:back + "/" + item))
                }
                if useWhisk && run == 0 {
                    let store = RecoveryStore(root: URL(fileURLWithPath:local + "/store-\(key)-false"))
                    let (point, undo) = try await store.undoPreview(using:[host])
                    _ = try await transfer(undo,store:store,undoing:point)
                    XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:back).isEmpty)
                }
            }
        }
    }
}
