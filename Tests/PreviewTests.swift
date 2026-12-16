import XCTest
@testable import PairSync

@MainActor
final class PreviewTests: XCTestCase {
    private func pair() throws -> (SyncEndpoint, SyncEndpoint) {
        try requireTools()
        let root = try temporaryDirectory()
        try createFolder(root + "/src")
        try createFolder(root + "/dst")
        return (.init(dir: root + "/src"), .init(dir: root + "/dst"))
    }

    func testPreviewClassifiesChangesAndLeavesBothTreesUntouched() async throws {
        let (src, dst) = try pair()
        try write(src.dir + "/update", "updated")
        try write(dst.dir + "/update", "old")
        try createFolder(dst.dir + "/conflict")
        try write(dst.dir + "/conflict/child")
        try write(src.dir + "/conflict")
        try write(src.dir + "/|line\nbreak")
        try write(dst.dir + "/extra")
        try FileManager.default.createSymbolicLink(atPath: dst.dir + "/link", withDestinationPath: "missing")
        try write(src.dir + "/link")
        let plan = try SyncPlan(from: src, to: dst, mode: .force, scope: .folder)
        let preview = try await plan.preview()
        XCTAssertEqual(preview.deletions, 2)
        XCTAssertEqual(preview.replacements, 2)
        XCTAssertEqual(preview.counts[.update], 1)
        XCTAssertEqual(preview.counts[.add], 1)
        XCTAssertEqual(preview.changes.first?.kind, .delete)
        XCTAssertTrue(preview.changes.contains { $0.path == "|line\nbreak" })
        XCTAssertEqual(try String(contentsOfFile: dst.dir + "/update", encoding: .utf8), "old")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dst.dir + "/conflict/child"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dst.dir + "/extra"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dst.dir + "/|line\nbreak"))
        try await apply(preview)
        let final = try await plan.preview()
        XCTAssertTrue(final.changes.isEmpty, "\(final.changes)")
    }

    func testTransferSizeCountsOnlyIncomingFileContentsIncludingNestedChanges() async throws {
        let (src, dst) = try pair()
        try createFolder(src.dir + "/folder")
        try write(src.dir + "/folder/empty")
        try write(src.dir + "/folder/movie", "0123456789")
        try write(src.dir + "/updated", "new data")
        try write(dst.dir + "/updated", "old")
        try write(src.dir + "/replacement", "yes")
        try createFolder(dst.dir + "/replacement")
        try write(dst.dir + "/obsolete", "removed")
        try FileManager.default.createSymbolicLink(atPath: src.dir + "/link", withDestinationPath: "updated")
        for name in ["unchanged", "metadata"] {
            try write(src.dir + "/" + name, "existing")
            try FileManager.default.copyItem(atPath: src.dir + "/" + name, toPath: dst.dir + "/" + name)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: src.dir + "/metadata")
        let plan = try SyncPlan(from: src, to: dst, mode: .force, scope: .folder)
        let preview = try await plan.preview()
        XCTAssertEqual(preview.transferBytes, 21)
        XCTAssertEqual(preview.transferFiles, 4)
        XCTAssertEqual(preview.transferSummary, "21 bytes in 4 files")
        XCTAssertTrue(preview.changes.contains { $0.path == "metadata" && $0.kind == .metadata })
        XCTAssertTrue(preview.changes.contains { $0.path == "replacement" && $0.kind == .replace })
        let verified = try await preview.verifiedCommand()
        XCTAssertTrue(verified.arguments.contains("--info=progress2"))
        XCTAssertFalse(plan.command(dryRun: true).arguments.contains("--info=progress2"))
        try await apply(preview)
        let finished = try await plan.preview()
        XCTAssertEqual(finished.transferFiles, 0)
        XCTAssertEqual(finished.transferBytes, 0)
    }

    func testPreviewSearchMatchesEscapedNamesAndKeepsOrdering() async throws {
        let changes = try [
            FileChange("*deleting  old.txt"),
            FileChange("PS|>f+++++++++|1|time|folder/Line\\#012Break.txt"),
            FileChange("PS|>f+++++++++|1|time|folder/line.txt")
        ]
        let escaped = try await PreviewFilter(search: #"LINE\nb"#).matching(changes)
        XCTAssertEqual(escaped.map(\.path), ["folder/Line\nBreak.txt"])
        let all = try await PreviewFilter(search: ".TXT").matching(changes)
        XCTAssertEqual(all, changes)
        let adds = try await PreviewFilter(kind: .add, search: ".txt").matching(changes)
        XCTAssertEqual(adds, Array(changes.suffix(2)))
        let empty = try await PreviewFilter(kind: .delete, search: "line").matching(changes)
        XCTAssertTrue(empty.isEmpty)

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await PreviewFilter(search: "line").matching(changes)
        }
        do {
            _ = try await task.value
            XCTFail("An obsolete search should stop")
        } catch is CancellationError {}
    }

    func testChangedDestinationsRequireANewPreview() async throws {
        let (src, dst) = try pair()
        try write(src.dir + "/new")
        try write(dst.dir + "/stale")
        let plan = try SyncPlan(from: src, to: dst, mode: .force, scope: .folder)
        let preview = try await plan.preview()
        try write(dst.dir + "/appeared-after-preview")
        do {
            _ = try await preview.verifiedCommand()
            XCTFail("A new deletion escaped review")
        } catch { XCTAssertTrue(error is UserError) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: dst.dir + "/appeared-after-preview"))

        let beforeSwap = try await plan.preview()
        try FileManager.default.moveItem(atPath: dst.dir, toPath: dst.dir + "-old")
        try FileManager.default.copyItem(atPath: dst.dir + "-old", toPath: dst.dir)
        let fresh = try await plan.preview()
        XCTAssertNotEqual(beforeSwap.folders, fresh.folders)
        do {
            _ = try await beforeSwap.verifiedCommand()
            XCTFail("A new destination with identical contents escaped review")
        } catch { XCTAssertTrue(error is UserError) }
    }

    func testEditingOrReplacingTheSameDestinationInvalidatesReview() async throws {
        let (src, dst) = try pair()
        try write(src.dir + "/incoming", "new contents")
        try write(dst.dir + "/incoming", "old")
        try write(dst.dir + "/obsolete", "old")
        let plan = try SyncPlan(from: src, to: dst, mode: .force, scope: .folder)
        let initial = try await plan.preview()
        try write(dst.dir + "/obsolete", "new")
        let edited = try await plan.preview()
        XCTAssertEqual(initial.changes, edited.changes, "rsync still says to delete the same name")
        XCTAssertNotEqual(initial.destinationVersions, edited.destinationVersions)
        await assertStale(initial)

        try FileManager.default.moveItem(atPath: dst.dir + "/incoming", toPath: src.dir + "-old")
        try write(dst.dir + "/incoming", "old")
        await assertStale(edited)
        XCTAssertEqual(try String(contentsOfFile: dst.dir + "/obsolete", encoding: .utf8), "new")
    }

    func testLocalFolderSwapAfterVerificationStopsBeforeLaunch() async throws {
        for swapSource in [true, false] {
            let (src, dst) = try pair()
            try write(src.dir + "/new", "incoming")
            try write(dst.dir + "/old", "keep")
            let plan = try SyncPlan(from: src, to: dst, mode: .force, scope: .folder)
            let command = try await plan.preview().verifiedCommand()
            let path = swapSource ? src.dir : dst.dir
            try FileManager.default.moveItem(atPath: path, toPath: path + "-previous")
            try createFolder(path)
            try write(path + "/important")
            do {
                _ = try await command.run()
                XCTFail("Should reject a changed endpoint")
            } catch { XCTAssertTrue(error.localizedDescription.contains("changed")) }
            XCTAssertTrue(FileManager.default.fileExists(atPath: path + "/important"))
            XCTAssertFalse(FileManager.default.fileExists(atPath: dst.dir + "/new"))
        }
    }

    func testCannotStartDestructiveRunWithUnreadableSource() async throws {
        let (src, dst) = try pair()
        try write(src.dir + "/unreadable", "data")
        try write(dst.dir + "/keep")
        let path = src.dir + "/unreadable"
        XCTAssertEqual(chmod(path, 0), 0)
        defer { _ = chmod(path, 0o600) }
        try XCTSkipIf(access(path, R_OK) == 0, "Requires an unprivileged account.")
        let plan = try SyncPlan(from: src, to: dst, mode: .force, scope: .folder)
        do {
            _ = try await plan.preview()
            XCTFail("Should stop before deleting anything")
        } catch { XCTAssertTrue(error.localizedDescription.contains("unreadable"), error.localizedDescription) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: dst.dir + "/keep"))
    }

    func testSameLengthSourceEditWithRestoredTimestampInvalidatesReview() async throws {
        let (src, dst) = try pair()
        let path = src.dir + "/incoming"
        let date = Date(timeIntervalSince1970: 1_650_000_000)
        try write(path, "abc")
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
        let plan = try SyncPlan(from: src, to: dst, mode: .slurp, scope: .selection(["incoming"]))
        let initial = try await plan.preview()
        try write(path, "xyz")
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
        let changed = try await plan.preview()
        XCTAssertEqual(initial.changes, changed.changes)
        XCTAssertNotEqual(initial.sourceVersions, changed.sourceVersions)
        await assertStale(initial)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dst.dir + "/incoming"))
    }

    func testCaseOnlyRenameCannotDeleteAnUnchangedFile() async throws {
        let (src, dst) = try pair()
        try write(src.dir + "/Case", "contents")
        try write(dst.dir + "/case", "contents")
        let plan = try SyncPlan(from: src, to: dst, mode: .force, scope: .folder)
        if pathconf(dst.dir, _PC_CASE_SENSITIVE) == 1 {
            let preview = try await plan.preview()
            XCTAssertEqual(preview.deletions, 1)
            XCTAssertEqual(preview.counts[.add], 1)
        } else {
            do {
                _ = try await plan.preview()
                XCTFail("A case-only rename requires manual review on a case-insensitive destination")
            } catch { XCTAssertTrue(error.localizedDescription.contains("same destination"), error.localizedDescription) }
        }
        XCTAssertEqual(try String(contentsOfFile: dst.dir + "/case", encoding: .utf8), "contents")
    }

    func testChecksumFindsSameLengthSameTimestampEdits() async throws {
        let (src, dst) = try pair()
        try write(src.dir + "/doc", "new")
        try write(dst.dir + "/doc", "old")
        let time = Date(timeIntervalSince1970: 1_650_000_000)
        for dir in [src.dir, dst.dir] {
            try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: dir + "/doc")
        }
        let normal = try SyncPlan(from: src, to: dst, mode: .slurp, scope: .selection(["doc"]))
        let quick = try await normal.preview()
        XCTAssertTrue(quick.changes.isEmpty)
        let checksummed = try SyncPlan(from: src, to: dst, mode: .slurp, scope: normal.scope, checksum: true)
        let preview = try await checksummed.preview()
        XCTAssertEqual(preview.counts[.update], 1)
        try await apply(preview)
        XCTAssertEqual(try String(contentsOfFile: dst.dir + "/doc", encoding: .utf8), "new")
    }

    func testSelectedSymlinkIsCopiedAsLinkAndDoesNotTraverseTarget() async throws {
        let (src, dst) = try pair()
        try createFolder(src.dir + "/folder")
        try write(src.dir + "/folder/file")
        try FileManager.default.createSymbolicLink(atPath: src.dir + "/link", withDestinationPath: "folder")
        let plan = try SyncPlan(from: src, to: dst, mode: .force, scope: .selection(["link"]))
        let preview = try await plan.preview()
        XCTAssertEqual(preview.changes.count, 1)
        XCTAssertEqual(preview.changes.first?.isLink, true)
        try await apply(preview)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: dst.dir + "/link"), "folder")
    }

    func testIncomingDirectoryReplacesLinkWithoutChangingItsTarget() async throws {
        let (src, dst) = try pair()
        let outside = try temporaryDirectory()
        try write(outside + "/keep", "original")
        try createFolder(src.dir + "/folder")
        try write(src.dir + "/folder/keep", "replacement")
        try FileManager.default.createSymbolicLink(atPath: dst.dir + "/folder", withDestinationPath: outside)
        let plan = try SyncPlan(from: src, to: dst, mode: .force, scope: .folder)
        let preview = try await plan.preview()
        XCTAssertEqual(preview.deletions, 0)
        XCTAssertEqual(preview.replacements, 1)
        XCTAssertEqual(preview.counts[.add], 1)
        try await apply(preview)
        XCTAssertEqual(try String(contentsOfFile: outside + "/keep", encoding: .utf8), "original")
        XCTAssertEqual(try String(contentsOfFile: dst.dir + "/folder/keep", encoding: .utf8), "replacement")
    }

    func testMissingSelectedFileAndUnknownPreviewLinesFailClosed() async throws {
        let (src, dst) = try pair()
        let plan = try SyncPlan(from: src, to: dst, mode: .force, scope: .selection(["vanished"]))
        do {
            _ = try await plan.preview()
            XCTFail("Missing item should stop preview")
        } catch { XCTAssertTrue(error is UserError) }
        XCTAssertThrowsError(try FileChange("unexpected diagnostic"))
        XCTAssertThrowsError(try FileChange("*deleting ../sibling"))
        XCTAssertEqual(try FileChange("*deleting   leading").path, "  leading")
        XCTAssertEqual(try FileChange(##"*deleting line\#134#012break"##).path, "line\nbreak")
        XCTAssertEqual(try FileChange(##"*deleting line\#134#134#012break"##).path, ##"line\#012break"##)
        XCTAssertEqual(try FileChange(##"*deleting cafe\#314\#134#201"##).path, "café")
        XCTAssertThrowsError(try FileChange(##"*deleting ..\#134#057sibling"##))
    }

    func testTenThousandSelectionsKeepTheOnlyDeletionAndPreserveSiblings() async throws {
        let (src, dst) = try pair()
        let names = (0..<10_000).map { "file-with-a-long-name-\($0)" }
        for name in names { try write(src.dir + "/" + name) }
        try createFolder(src.dir + "/folder")
        try createFolder(dst.dir + "/folder")
        try write(dst.dir + "/folder/.hidden")
        try write(dst.dir + "/unselected")
        let plan = try SyncPlan(from: src, to: dst, mode: .force, scope: .selection(names + ["folder"]))
        let preview = try await plan.preview()
        XCTAssertEqual(preview.deletions, 1)
        XCTAssertEqual(preview.changes.first?.path, "folder/.hidden")
        XCTAssertEqual(preview.counts[.add], names.count)
        XCTAssertLessThan(plan.command(dryRun: true).arguments.count, 20)
        let history = try temporaryDirectory()
        let store = RecoveryStore(root: URL(fileURLWithPath: history + "/recovery"))
        _ = try await transfer(preview, store: store)
        let items = try FileManager.default.contentsOfDirectory(atPath: dst.dir)
        XCTAssertEqual(Set(items), Set(names + ["folder", "unselected"]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dst.dir + "/folder/.hidden"))
        let (point, undo) = try await store.undoPreview(using: [])
        XCTAssertEqual(undo.deletions, 10_000)
        _ = try await transfer(undo, store: store, undoing: point)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: dst.dir)), ["folder", "unselected"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: dst.dir + "/folder/.hidden"))
    }
}
