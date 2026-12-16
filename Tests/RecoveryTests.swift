import XCTest
@testable import PairSync

extension XCTestCase {
    @MainActor
    func transfer(_ preview: SyncPreview, store: RecoveryStore, undoing original: RecoveryPoint? = nil) async throws -> RecoveryPoint {
        let run = try await store.prepare(preview, undoing: original)
        _ = try await run.verifiedCommand().run().output()
        try await run.finish()
        return run.saved
    }
}

@MainActor
final class RecoveryTests: XCTestCase {
    private let fm = FileManager.default

    private func fixture(_ scope: SyncScope = .folder, mode: SyncMode = .mirror) throws -> (SyncPlan, RecoveryStore) {
        try requireTools()
        let root = try temporaryDirectory()
        try createFolder(root + "/source")
        try createFolder(root + "/target")
        let plan = try SyncPlan(from: .init(dir: root + "/source"), to: .init(dir: root + "/target"),
                                mode: mode, scope: scope, checksum: true)
        return (plan, RecoveryStore(root: URL(fileURLWithPath: root + "/history")))
    }

    private func contents(_ path: String) throws -> String {
        try String(contentsOfFile: path, encoding: .utf8)
    }

    private func sync(_ plan: SyncPlan, _ store: RecoveryStore) async throws -> RecoveryPoint {
        let point = try await transfer(plan.preview(), store: store)
        let latest = try store.lastSync()
        XCTAssertEqual(latest.id, point.id)
        return latest
    }

    private func undo(_ store: RecoveryStore) async throws {
        let (point, undo) = try await store.undoPreview(using: [])
        XCTAssertTrue(undo.plan.isUndo)
        _ = try await transfer(undo, store: store, undoing: point)
        XCTAssertFalse(store.hasLatest)
    }

    func testSparseFilesStaySmallDuringSyncCaptureAndUndo() async throws {
        let (plan, store) = try fixture(.selection(["database"]))
        let source = plan.source.dir + "/database"
        let target = plan.destination.dir + "/database"
        // APFS on Apple silicon can allocate gaps up to 16 MiB between
        // writes. Verify that both originals are actually sparse first.
        let length = 64 * 1024 * 1024
        let incoming = try makeSparseFile(source, length: length, seed: 0x48)
        let original = try makeSparseFile(target, length: length, seed: 0x23)
        try assertSparseCopy(source, bytes: incoming)
        try assertSparseCopy(target, bytes: original)
        let preview = try await plan.preview()
        XCTAssertEqual(preview.transferBytes, Int64(length))
        let point = try await transfer(preview, store: store)
        let saved = store.archive(point).dir + "/database"
        try assertSparseCopy(target, bytes: incoming)
        try assertSparseCopy(saved, bytes: original)
        try await undo(store)
        try assertSparseCopy(target, bytes: original)
    }

    func testLargeRecoveryFileIsIndependentOfAnOpenOriginal() async throws {
        let (plan, store) = try fixture(.selection(["large"]), mode: .update)
        let target = URL(fileURLWithPath: plan.destination.dir + "/large")
        let original = Data(repeating: 0x41, count: 8 << 20)
        try original.write(to: target)
        try write(plan.source.dir + "/large", "replacement")
        let prior = try FileVersion(target.path)
        let writer = try FileHandle(forWritingTo: target)
        defer { try? writer.close() }
        let point = try await sync(plan, store)
        let backup = URL(fileURLWithPath: store.archive(point).dir + "/large")
        XCTAssertNotEqual(try FileVersion(backup.path).id, prior.id)
        try writer.write(contentsOf: Data("edit".utf8))
        XCTAssertEqual(try Data(contentsOf: backup), original)
        try await undo(store)
        XCTAssertEqual(try Data(contentsOf: target), original)
    }

    private func assertCannotUndo(_ store: RecoveryStore, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await store.undoPreview(using: [])
            XCTFail("Allowed unsafe undo", file: file, line: line)
        } catch { XCTAssertTrue(error is UserError, "\(error)", file: file, line: line) }
    }

    func testRestoreMirrorAfterRestartIncludingBothTypeReplacementsAndLinks() async throws {
        let (plan, store) = try fixture()
        let src = plan.source.dir, dst = plan.destination.dir
        try write(src + "/report", "new contents")
        try write(dst + "/report", "old contents")
        try write(src + "/becomes-file", "replaced a directory")
        try createFolder(dst + "/becomes-file/child")
        try write(dst + "/becomes-file/child/.hidden", "valuable")
        try write(dst + "/becomes-directory", "original")
        try createFolder(src + "/becomes-directory")
        try write(src + "/becomes-directory/new")
        try write(dst + "/lost", "deleted")
        try write(src + "/added", "added")
        try fm.createSymbolicLink(atPath: dst + "/link", withDestinationPath: "missing")
        try write(src + "/link", "new")
        let point = try await sync(plan, store)
        let saved = store.archive(point).dir
        XCTAssertEqual(try contents(saved + "/report"), "old contents")
        XCTAssertEqual(try contents(dst + "/report"), "new contents")
        XCTAssertFalse(fm.fileExists(atPath: saved + "/added"))
        XCTAssertFalse(fm.fileExists(atPath: dst + "/lost"))
        XCTAssertEqual(try contents(dst + "/becomes-file"), "replaced a directory")
        XCTAssertEqual(try contents(dst + "/link"), "new")
        try fm.removeItem(atPath: src)
        try await undo(RecoveryStore(root: store.root))
        XCTAssertEqual(try contents(dst + "/report"), "old contents")
        XCTAssertEqual(try contents(dst + "/becomes-file/child/.hidden"), "valuable")
        XCTAssertEqual(try contents(dst + "/becomes-directory"), "original")
        XCTAssertEqual(try contents(dst + "/lost"), "deleted")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: dst + "/link"), "missing")
        XCTAssertFalse(fm.fileExists(atPath: dst + "/added"))
    }

    func testLiteralSelectionPreservesUnlistedSiblingsAndLaterUnrelatedWork() async throws {
        let names = ["a*b", "what?", "[123]", "a\\b", #"\?[]*"#, "x\ny", "# ;", "-dash", "sub"]
        let (plan, store) = try fixture(.selection(names), mode: .update)
        let src = plan.source.dir, dst = plan.destination.dir
        try createFolder(src + "/sub")
        try createFolder(dst + "/sub")
        for name in names.dropLast() + ["sub/file"] {
            try write(src + "/" + name, "new")
            try write(dst + "/" + name, "previous " + name)
        }
        for name in ["acb", "what!", "1", "sub/untouched"] { try write(dst + "/" + name, "keep") }
        let point = try await sync(plan, store)
        let saved = store.archive(point).dir
        for name in ["acb", "what!", "1", "sub/untouched"] {
            XCTAssertFalse(fm.fileExists(atPath: saved + "/" + name))
        }
        try write(dst + "/other", "later")
        try write(dst + "/sub/untouched", "newer unrelated work")
        try await undo(store)
        for name in names.dropLast() + ["sub/file"] {
            XCTAssertEqual(try contents(dst + "/" + name), "previous " + name)
        }
        XCTAssertEqual(try contents(dst + "/other"), "later")
        XCTAssertEqual(try contents(dst + "/sub/untouched"), "newer unrelated work")
    }

    func testAdditionsOnlyAndInterruptedSecondSyncInvalidatePreviousUndo() async throws {
        let (plan, store) = try fixture(.selection(["new"]))
        let dst = plan.destination.dir
        try write(plan.source.dir + "/new", "first")
        let point = try await sync(plan, store)
        XCTAssertTrue(point.paths.before.isEmpty)
        try await undo(store)
        XCTAssertFalse(fm.fileExists(atPath: dst + "/new"))
        _ = try await sync(plan, store)
        try write(plan.source.dir + "/new", "second")
        let next = try await store.prepare(plan.preview())
        XCTAssertTrue(store.hasLatest)
        let command = try await next.verifiedCommand()
        XCTAssertTrue(store.hasLatest)
        _ = try await command.run().output()
        // Simulate interruption before finish() publishes the new receipt.
        XCTAssertFalse(store.hasLatest)
        XCTAssertEqual(try contents(store.archive(next.saved).dir + "/new"), "first")
        XCTAssertEqual(try contents(dst + "/new"), "second")
    }

    func testLaterEditsAndDestinationSwapsPreventUndo() async throws {
        let (plan, store) = try fixture(.selection(["file"]))
        let dst = plan.destination.dir
        try write(plan.source.dir + "/file", "new")
        try write(dst + "/file", "old")
        let point = try await sync(plan, store)
        let (_, review) = try await store.undoPreview(using: [])
        let oldDate = try fm.attributesOfItem(atPath: dst + "/file")[.modificationDate]
        try write(dst + "/file", "own")
        try fm.setAttributes([.modificationDate: try XCTUnwrap(oldDate)], ofItemAtPath: dst + "/file")
        await assertStale(review)
        await assertCannotUndo(store)
        do {
            _ = try await store.prepare(review, undoing: point)
            XCTFail("Ignored a same-size edit after the preview")
        } catch { XCTAssertTrue(error is UserError) }
        XCTAssertEqual(try contents(dst + "/file"), "own")
        try fm.moveItem(atPath: dst, toPath: dst + "-orig")
        try createFolder(dst)
        try write(dst + "/file", "new")
        await assertCannotUndo(store)
    }

    func testRecreatedDeletionAndTamperedBackupStayUntouched() async throws {
        let (plan, store) = try fixture()
        let dst = plan.destination.dir
        try write(dst + "/old", "original")
        let point = try await sync(plan, store)
        try write(dst + "/old", "recreated")
        await assertCannotUndo(store)
        XCTAssertEqual(try contents(dst + "/old"), "recreated")
        try fm.removeItem(atPath: dst + "/old")
        try write(store.archive(point).dir + "/old", "tampered")
        await assertCannotUndo(store)
        XCTAssertFalse(fm.fileExists(atPath: dst + "/old"))
        try write(store.root.appending(path: "Latest.json").path, "{}")
        await assertCannotUndo(store)
    }

    func testPrivateStorageAndNestedSelections() async throws {
        let (plan, store) = try fixture()
        try write(plan.source.dir + "/file", "new")
        try write(plan.destination.dir + "/file", "original")
        let privateFolder = try store.openFolder()
        let permissions = try fm.attributesOfItem(atPath: privateFolder.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o700)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: privateFolder.path)
        XCTAssertThrowsError(try store.openFolder())
        let alias = privateFolder.path + "-link"
        try fm.createSymbolicLink(atPath: alias, withDestinationPath: plan.source.dir)
        XCTAssertThrowsError(try RecoveryStore(root: URL(fileURLWithPath: alias)).openFolder())
        for endpoint in [plan.source, plan.destination] {
            let nested = RecoveryStore(root: URL(fileURLWithPath: endpoint.dir + "/Library/Recovery"))
            XCTAssertThrowsError(try nested.checkPlacement(plan))
            XCTAssertFalse(fm.fileExists(atPath: endpoint.dir + "/Library"))
        }
        let home = RecoveryStore(root: URL(fileURLWithPath: plan.destination.dir + "/Library/Recovery"))
        let selected = try SyncPlan(from: plan.source, to: plan.destination, mode: .mirror, scope: .selection(["file"]))
        _ = try await sync(selected, home)
        try await undo(home)
        XCTAssertEqual(try contents(plan.destination.dir + "/file"), "original")
        let unsafe = try SyncPlan(from: plan.source, to: plan.destination, mode: .mirror, scope: .selection(["Library"]))
        XCTAssertThrowsError(try home.checkPlacement(unsafe))
    }

    func testDirectoryMetadataOnlyAndAChangedParentAfterSelection() async throws {
        let (plan, store) = try fixture()
        let src = plan.source.dir, dst = plan.destination.dir
        try fm.setAttributes([.posixPermissions: 0o750], ofItemAtPath: src)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dst)
        let point = try await sync(plan, store)
        XCTAssertTrue(point.paths.rootChanged)
        XCTAssertTrue(point.paths.all.isEmpty)
        XCTAssertEqual(try fm.attributesOfItem(atPath: dst)[.posixPermissions] as? Int, 0o750)
        try await undo(store)
        XCTAssertEqual(try fm.attributesOfItem(atPath: dst)[.posixPermissions] as? Int, 0o700)

        try write(src + "/file", "new")
        let selected = try SyncPlan(from: plan.source, to: plan.destination, mode: .update, scope: .selection(["file"]))
        _ = try await sync(selected, store)
        try fm.setAttributes([.posixPermissions: 0o740], ofItemAtPath: dst)
        await assertCannotUndo(store)
        XCTAssertEqual(try fm.attributesOfItem(atPath: dst)[.posixPermissions] as? Int, 0o740)
    }

    func testConcurrentTransferAndSnapshotTamperingAreBlockedBeforeWriting() async throws {
        let (plan, store) = try fixture()
        try write(plan.source.dir + "/income", "new")
        try write(plan.destination.dir + "/loss", "old")
        let preview = try await plan.preview()
        let first = try await store.prepare(preview)
        do {
            _ = try await RecoveryStore(root: store.root).prepare(preview)
            XCTFail("Two running transfers could race to publish recovery data")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Another PairSync")) }
        try write(store.archive(first.saved).dir + "/loss", "changed")
        do {
            _ = try await first.verifiedCommand()
            XCTFail("Allowed a damaged backup")
        } catch { XCTAssertTrue(error is UserError) }
        XCTAssertEqual(try contents(plan.destination.dir + "/loss"), "old")
        XCTAssertFalse(fm.fileExists(atPath: plan.destination.dir + "/income"))
    }

    func testEditsDuringFinalVerificationLeaveManualRecovery() async throws {
        let (folders, store) = try fixture()
        let plan = try SyncPlan(from: folders.source, to: folders.destination,
                                mode: .update, scope: .selection(["report"]))
        try write(plan.source.dir + "/report", "incoming")
        try write(plan.destination.dir + "/report", "old report")
        let prepared = try await store.prepare(plan.preview())
        _ = try await prepared.verifiedCommand().run().output()
        let time = try fm.attributesOfItem(atPath: plan.destination.dir + "/report")[.modificationDate]
        try write(plan.destination.dir + "/report", "new work")
        try fm.setAttributes([.modificationDate: try XCTUnwrap(time)], ofItemAtPath: plan.destination.dir + "/report")
        do {
            try await prepared.finish()
            XCTFail("Published undo over an unexpected edit")
        } catch { XCTAssertTrue(error is UserError) }
        XCTAssertFalse(store.hasLatest)
        XCTAssertEqual(try contents(store.archive(prepared.saved).dir + "/report"), "old report")
        XCTAssertEqual(try contents(plan.destination.dir + "/report"), "new work")
    }

    func testRecoveryFiltersRejectTraversalEvenWithCombiningCharacters() throws {
        let src = SyncEndpoint(dir: "/source"), dst = SyncEndpoint(dir: "/destination")
        for path in ["", ".", "..", "/bad", "a//b", "a/../b", "a/\u{301}/../child", "x\0y", "x/"] {
            XCTAssertThrowsError(try SyncPlan(from: src, to: dst, mode: .mirror, scope: .recovery([path])))
        }
        XCTAssertEqual("parent/\u{301}odd".firstComponent, "parent")
    }
}
