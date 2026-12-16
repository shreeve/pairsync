import XCTest
@testable import PairSync

@MainActor
final class WorkspaceTests: XCTestCase {
    private func workspace() async throws -> Workspace {
        try requireTools()
        let root = try temporaryDirectory()
        try createFolder(root + "/left")
        try createFolder(root + "/right")
        try write(root + "/left/café", "new")
        try write(root + "/left/.hidden")
        try write(root + "/right/stale")
        let key = "PairSyncTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: key) }
        let ws = Workspace(leftPath: root + "/left", rightPath: root + "/right", defaults: defaults,
                           recovery: RecoveryStore(root: URL(fileURLWithPath: root + "/recovery")))
        try await waitFor { ws.canPreview }
        return ws
    }

    func testNavigationClearsRowsAndGatesBothCommandPaths() async throws {
        let ws = try await workspace()
        ws.left.selectAll()
        let old = ws.left.path
        ws.left.open(ws.right.path)
        XCTAssertTrue(ws.left.isLoading)
        XCTAssertTrue(ws.left.items.isEmpty)
        ws.left.selectAll()
        XCTAssertTrue(ws.left.selection.isEmpty)
        XCTAssertThrowsError(try ws.left.scope())
        ws.preview(.force)
        ws.preview(.force, direction: .rightToLeft)
        XCTAssertFalse(ws.isWorking)
        XCTAssertNil(ws.review)
        ws.left.open(old + "/missing")
        try await waitFor { !ws.left.isLoading }
        XCTAssertNotNil(ws.left.loadError)
        XCTAssertTrue(ws.left.selection.isEmpty)
        XCTAssertFalse(ws.canPreview)
        ws.left.open(ws.right.path)
        ws.left.open(old)
        try await waitFor { ws.canPreview }
        XCTAssertEqual(ws.left.visibleItems.map(\.name), ["café"])
    }

    func testHiddenItemsCannotStaySelectedWhileInvisible() async throws {
        let ws = try await workspace()
        XCTAssertEqual(ws.left.hiddenCount, 1)
        ws.showHidden = true
        ws.left.selectAll()
        XCTAssertEqual(ws.left.selection.count, 2)
        ws.showHidden = false
        XCTAssertEqual(try ws.left.scope(), .selection(["café"]))
        ws.left.refresh()
        try await waitFor { ws.left.isReady }
        XCTAssertEqual(try ws.left.scope(), .selection(["café"]))
    }

    func testKeyboardSelectionRejectsStaleRowPositions() async throws {
        let ws = try await workspace()
        let first = try XCTUnwrap(ws.left.visibleItems.first)
        ws.left.toggle(first, at: -1)
        ws.left.toggle(first, at: 1)
        ws.showHidden = true
        XCTAssertNotEqual(ws.left.visibleItems[0], first)
        ws.left.toggle(first, at: 0)
        XCTAssertTrue(ws.left.selection.isEmpty)
        ws.left.toggle(first, at: 1)
        XCTAssertEqual(try ws.left.scope(), .selection(["café"]))
        ws.left.toggle(first, at: 1)
        XCTAssertTrue(ws.left.selection.isEmpty)
    }

    func testLostSelectionNeverExpandsToEntireFolder() async throws {
        let ws = try await workspace()
        ws.showHidden = true
        ws.left.toggle(try XCTUnwrap(ws.left.items.first(where: \.isHidden)))
        ws.showHidden = false
        XCTAssertTrue(ws.left.selectionNeedsReview)
        XCTAssertThrowsError(try ws.left.scope())
        ws.preview(.force)
        XCTAssertFalse(ws.isWorking)
        XCTAssertNil(ws.review)
        XCTAssertNotNil(ws.error)
        ws.error = nil
        ws.left.selectAll()
        XCTAssertEqual(try ws.left.scope(), .selection(["café"]))
        try FileManager.default.removeItem(atPath: ws.left.path + "/café")
        ws.left.refresh()
        try await waitFor { ws.left.isReady }
        ws.left.selectAll()
        XCTAssertThrowsError(try ws.left.scope())
        ws.left.deselectAll()
        XCTAssertEqual(try ws.left.scope(), .folder)
    }

    func testFailedOrPendingSSHNeverTargetsLocalFolder() async throws {
        let ws = try await workspace()
        let original = ws.right.endpoint
        ws.right.beginConnection()
        ws.preview(.force)
        XCTAssertFalse(ws.canPreview)
        ws.right.hostInput = "-invalid"
        ws.right.connect()
        XCTAssertEqual(ws.right.connectError?.reason, .address)
        ws.right.hostInput = "valid"
        XCTAssertNil(ws.right.connectError)
        ws.preview(.slurp, direction: .rightToLeft)
        XCTAssertFalse(ws.isWorking)
        XCTAssertFalse(ws.canPreview)
        ws.right.cancelConnect()
        XCTAssertEqual(ws.right.endpoint, original)
        XCTAssertTrue(ws.canPreview)
    }

    func testPartialTransferRefreshesDestinationAndKeepsWarning() async throws {
        let ws = try await workspace()
        let locked = ws.left.path + "/locked"
        try write(ws.right.path + "/café", "original bytes")
        try write(locked, "unreadable")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        ws.left.refresh()
        try await waitFor { ws.left.isReady }
        ws.preview(.slurp)
        try await waitFor { !ws.isWorking }
        let review = try XCTUnwrap(ws.review, ws.error ?? "")
        ws.apply(review)
        try await waitFor { !ws.isWorking && ws.right.isReady }
        XCTAssertTrue(ws.right.items.contains { $0.name == "café" })
        XCTAssertFalse(ws.right.items.contains { $0.name == "locked" })
        XCTAssertTrue(ws.log.entries.last?.message.contains("exit 23") == true)
        XCTAssertTrue(ws.status.contains("Partial"))
        XCTAssertFalse(ws.hasUndo)
        let folders = try FileManager.default.contentsOfDirectory(at: ws.recovery.root, includingPropertiesForKeys: nil,
                                                                options: .skipsHiddenFiles)
        let saved = try XCTUnwrap(folders.first).appending(path: "Before/café")
        XCTAssertEqual(try String(contentsOf: saved, encoding: .utf8), "original bytes")
    }

    func testUndoRequiresReviewAfterNavigationAndRefreshesOnlyOriginalDestination() async throws {
        let ws = try await workspace()
        let target = ws.right.path
        ws.preview(.force)
        try await waitFor { !ws.isWorking }
        XCTAssertFalse(ws.hasUndo)
        ws.apply(try XCTUnwrap(ws.review))
        try await waitFor { ws.canPreview }
        XCTAssertTrue(ws.hasUndo, ws.error ?? ws.status)
        XCTAssertEqual(Set(ws.right.items.map(\.name)), [".hidden", "café"])
        ws.left.open(target)
        ws.right.open(ws.left.home + "/this-path-should-not-exist-\(UUID())")
        try await waitFor { ws.left.isReady && !ws.right.isLoading }
        ws.undoLastSync()
        try await waitFor { !ws.isWorking }
        let dismissed = try XCTUnwrap(ws.review, ws.error ?? "")
        XCTAssertTrue(dismissed.preview.plan.isUndo)
        XCTAssertEqual(dismissed.preview.plan.destination.dir, target)
        XCTAssertEqual(dismissed.preview.deletions, 2)
        ws.dismissReview()
        ws.apply(dismissed)
        XCTAssertFalse(ws.isWorking)
        XCTAssertTrue(ws.hasUndo)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target + "/stale"))
        ws.undoLastSync()
        try await waitFor { !ws.isWorking }
        let undo = try XCTUnwrap(ws.review, ws.error ?? "")
        ws.apply(undo)
        try await waitFor { !ws.isWorking && ws.left.isReady }
        XCTAssertNil(ws.error)
        XCTAssertEqual(ws.left.items.map(\.name), ["stale"])
        XCTAssertEqual(ws.status, "Last sync undone")
        XCTAssertFalse(ws.hasUndo)
        ws.undoLastSync()
        XCTAssertFalse(ws.isWorking)
    }

    func testCancellationBeforeCopyKeepsOriginalAndNoUndo() async throws {
        let ws = try await workspace()
        ws.preview(.force)
        try await waitFor { !ws.isWorking }
        ws.apply(try XCTUnwrap(ws.review))
        XCTAssertEqual(ws.activity, .saving)
        ws.cancel()
        try await waitFor { !ws.isWorking }
        XCTAssertNil(ws.error)
        XCTAssertTrue(ws.status.contains("Destination unchanged"))
        XCTAssertFalse(ws.hasUndo)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: ws.right.path), ["stale"])
    }

    func testBackupFailureDoesNotStartTransfer() async throws {
        let ws = try await workspace()
        ws.preview(.force)
        try await waitFor { !ws.isWorking }
        let approval = try XCTUnwrap(ws.review)
        try write(ws.recovery.root.path, "occupied")
        ws.apply(approval)
        try await waitFor { !ws.isWorking }
        XCTAssertNotNil(ws.error)
        XCTAssertFalse(ws.hasUndo)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: ws.right.path), ["stale"])
        XCTAssertEqual(try String(contentsOf: ws.recovery.root, encoding: .utf8), "occupied")
    }

    func testLaterEditBetweenUndoPreviewAndConfirmationIsPreserved() async throws {
        let ws = try await workspace()
        ws.left.selectAll()
        ws.preview(.slurp)
        try await waitFor { !ws.isWorking }
        ws.apply(try XCTUnwrap(ws.review))
        try await waitFor { !ws.isWorking && ws.right.isReady }
        ws.undoLastSync()
        try await waitFor { !ws.isWorking }
        let undo = try XCTUnwrap(ws.review, ws.error ?? "")
        try write(ws.right.path + "/café", "newer work")
        ws.apply(undo)
        try await waitFor { !ws.isWorking }
        XCTAssertNotNil(ws.error)
        XCTAssertTrue(ws.hasUndo)
        XCTAssertEqual(try String(contentsOfFile: ws.right.path + "/café", encoding: .utf8), "newer work")
    }

    func testPreviewDoesNotExecuteOrAllowDirectionChanges() async throws {
        let ws = try await workspace()
        ws.chooseDirection(.leftToRight)
        ws.chooseDirection(.leftToRight)
        XCTAssertEqual(ws.direction, .leftToRight)
        ws.left.selectAll()
        ws.preview(.force, direction: .rightToLeft)
        ws.preview(.slurp, direction: .leftToRight)
        try await waitFor { !ws.isWorking }
        let review = try XCTUnwrap(ws.review, ws.error ?? "")
        XCTAssertEqual(review.preview.plan.direction, .rightToLeft)
        XCTAssertEqual(review.preview.plan.mode, .force)
        XCTAssertEqual(review.preview.plan.scope, .folder)
        XCTAssertEqual(review.preview.deletions, 2)
        ws.chooseDirection(.leftToRight)
        XCTAssertEqual(ws.direction, .rightToLeft)
        ws.dismissReview()
        ws.apply(review)
        XCTAssertFalse(ws.isWorking)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ws.left.path + "/café"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ws.left.path + "/stale"))
    }

    func testSelectedForceRequiresConfirmationAndKeepsOtherFiles() async throws {
        let ws = try await workspace()
        ws.left.selectAll()
        ws.preview(.force)
        try await waitFor { !ws.isWorking }
        let review = try XCTUnwrap(ws.review, ws.error ?? "")
        XCTAssertEqual(review.preview.plan.scope, .selection(["café"]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ws.right.path + "/café"))
        ws.apply(review)
        ws.apply(review)
        try await waitFor { !ws.isWorking && !ws.right.isLoading }
        XCTAssertNil(ws.error)
        XCTAssertEqual(Set(ws.right.items.map(\.name)), ["café", "stale"])
        XCTAssertTrue(ws.log.entries.contains { $0.message.contains("café") })
        XCTAssertEqual(ws.log.entries.last?.message, "✓ Sync completed")
    }

    func testRefreshInvalidatesConfirmationEvenAtSamePath() async throws {
        let ws = try await workspace()
        ws.preview(.force)
        try await waitFor { !ws.isWorking }
        let review = try XCTUnwrap(ws.review)
        ws.left.refresh()
        try await waitFor { ws.left.isReady }
        ws.apply(review)
        try await waitFor { !ws.isWorking }
        XCTAssertNotNil(ws.error)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: ws.right.path), ["stale"])
    }

    func testCancellingPreviewKeepsLockUntilCleanup() async throws {
        let ws = try await workspace()
        ws.preview(.force)
        ws.cancel()
        XCTAssertEqual(ws.activity, .stopping)
        ws.preview(.slurp)
        XCTAssertEqual(ws.activity, .stopping)
        try await waitFor { !ws.isWorking }
        XCTAssertEqual(ws.status, "Preview cancelled")
        XCTAssertNil(ws.error)
        XCTAssertNil(ws.review)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: ws.right.path), ["stale"])
    }

    func testStaleDeleteCannotRemoveReplacement() async throws {
        let ws = try await workspace()
        let item = try XCTUnwrap(ws.right.items.first)
        ws.requestDeletion(item, on: .right)
        try await waitFor { !ws.isWorking }
        let request = try XCTUnwrap(ws.deletion)
        try FileManager.default.moveItem(atPath: item.path, toPath: item.path + ".previous")
        try write(item.path, "replacement")
        ws.remove(request)
        try await waitFor { !ws.isWorking && ws.right.isReady }
        XCTAssertNotNil(ws.error)
        XCTAssertEqual(try String(contentsOfFile: item.path, encoding: .utf8), "replacement")
    }
}
