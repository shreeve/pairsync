import XCTest
@testable import PairSync

@MainActor
final class WorkspaceTests: XCTestCase {
    private func workspace(defaults supplied: UserDefaults? = nil) async throws -> Workspace {
        try requireTools()
        let root = try temporaryDirectory()
        try createFolder(root + "/left")
        try createFolder(root + "/right")
        try write(root + "/left/café", "new")
        try write(root + "/left/.hidden")
        try write(root + "/right/stale")
        let key = "PairSyncTests.\(UUID())"
        let defaults = try XCTUnwrap(supplied ?? UserDefaults(suiteName: key))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: key) }
        let ws = Workspace(leftPath: root + "/left", rightPath: root + "/right", defaults: defaults,
                           recovery: RecoveryStore(root: URL(fileURLWithPath: root + "/recovery")))
        try await waitFor { ws.canPreview }
        return ws
    }

    func testUpdaterWaitsForSyncUndoAndAlertsBeforeRelaunching() async throws {
        let ws = try await workspace()
        let updates = ws.updates
        XCTAssertFalse(updates.postponeIfBusy { XCTFail("An idle updater handles its own installation") })
        var completions = [String]()
        ws.left.selectAll()
        ws.preview(.update)
        try await waitFor { !ws.isWorking }
        ws.apply(try XCTUnwrap(ws.review))
        XCTAssertTrue(updates.postponeIfBusy { completions.append(ws.status) })
        XCTAssertTrue(completions.isEmpty)
        try await waitFor { ws.canPreview && completions.count == 1 }
        XCTAssertEqual(completions, ["Sync completed"])

        ws.undoLastSync()
        try await waitFor { !ws.isWorking }
        ws.apply(try XCTUnwrap(ws.review))
        XCTAssertTrue(updates.postponeIfBusy { completions.append(ws.status) })
        try await waitFor { ws.canPreview && completions.count == 2 }
        XCTAssertEqual(completions, ["Sync completed", "Last sync undone"])

        ws.showingSettings = true
        XCTAssertTrue(updates.postponeIfBusy { completions.append("ready") })
        ws.error = "A warning to review"
        ws.showingSettings = false
        await Task.yield()
        XCTAssertEqual(completions.count, 2)
        ws.error = nil
        try await waitFor { completions.count == 3 }
        XCTAssertEqual(completions.last, "ready")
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
        ws.preview(.mirror)
        ws.preview(.mirror, direction: .rightToLeft)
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

    func testRefreshKeepsRowsVisibleButInactiveUntilTheReplacementArrives() async throws {
        let ws = try await workspace()
        defer { ws.stop() }
        let pane = ws.left
        let rows = pane.visibleItems
        let first = try XCTUnwrap(rows.first)
        try write(pane.path + "/added")
        pane.refresh()
        XCTAssertTrue(pane.isLoading)
        XCTAssertEqual(pane.visibleItems, rows)
        pane.toggle(first)
        ws.previewFile(first, on: .left)
        XCTAssertTrue(pane.selection.isEmpty)
        XCTAssertNil(ws.filePreview)
        XCTAssertFalse(ws.canPreview)
        try await waitFor { ws.canPreview }
        XCTAssertEqual(pane.visibleItems.map(\.name), ["added", "café"])
        try FileManager.default.removeItem(atPath: pane.path)
        pane.refresh()
        try await waitFor { !pane.isLoading }
        XCTAssertNotNil(pane.loadError)
        XCTAssertTrue(pane.visibleItems.isEmpty)
        XCTAssertTrue(pane.items.isEmpty)
    }

    func testQuickLookKeepsSelectionAndOnlyOpensVisibleRegularFiles() async throws {
        let ws = try await workspace()
        defer { ws.stop() }
        let file = try XCTUnwrap(ws.left.visibleItems.first)
        ws.left.selectAll()
        let revision = ws.left.revision
        ws.previewFile(file, on: .right)
        XCTAssertNil(ws.filePreview)
        ws.previewFile(file, on: .left)
        let request = try XCTUnwrap(ws.filePreview)
        XCTAssertTrue(ws.locked)
        ws.preview(.mirror)
        XCTAssertFalse(ws.isWorking)
        XCTAssertFalse(request.needsConsent)
        let local = try await request.load()
        XCTAssertEqual(local.url.path, file.path)
        local.discardTemporaryCopy()
        ws.dismissFilePreview()
        XCTAssertTrue(ws.canPreview)
        XCTAssertEqual(ws.left.revision, revision)
        XCTAssertEqual(ws.left.selection, [file.path])
        XCTAssertEqual(try String(contentsOf: local.url, encoding: .utf8), "new")

        try FileManager.default.removeItem(atPath: file.path)
        try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: ws.right.path + "/stale")
        do {
            _ = try await request.load()
            XCTFail("A replaced file must not redirect the preview through a symlink")
        } catch { XCTAssertTrue(error is UserError) }
    }

    func testLargeSSHPreviewRequiresConsentBeforeConnecting() async throws {
        let endpoint = SyncEndpoint(host: try XCTUnwrap(RemoteHost("invalid.test")), dir: "/data")
        let item = FileItem(path: "/data/movie.mov", name: "movie.mov", isDirectory: false, isHidden: false,
                            size: 15_000_000_000, modified: nil)
        let request = FilePreview(item: item, side: .right, endpoint: endpoint)
        XCTAssertTrue(request.needsConsent)
        XCTAssertFalse(FilePreview(item: item, side: .right, endpoint: SyncEndpoint(dir: "/data")).needsConsent)
        do {
            _ = try await request.load()
            XCTFail("A large download started without approval")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Confirm the download")) }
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
        ws.preview(.mirror)
        XCTAssertFalse(ws.isWorking)
        XCTAssertNil(ws.review)
        let prompt = try XCTUnwrap(ws.folderPrompt)
        XCTAssertEqual(prompt.plan.scope, .folder)
        ws.dismissFolderPrompt()
        ws.confirmFolder(prompt)
        XCTAssertFalse(ws.isWorking)
        XCTAssertTrue(ws.left.selectionNeedsReview)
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

    func testRangeSelectionShrinksReversesAndKeepsDisjointGroups() async throws {
        let ws = try await workspace()
        let pane = ws.left
        for i in 1...6 { try write(pane.path + "/file\(i)") }
        pane.refresh()
        try await waitFor { pane.isReady }
        let rows = pane.visibleItems
        pane.toggle(rows[3])
        pane.selectRange(to: 6, from: 3, adding: false)
        XCTAssertEqual(pane.selection, Set(rows[3...6].map(\.id)))
        pane.selectRange(to: 4, from: 6, adding: false)
        XCTAssertEqual(pane.selection, Set(rows[3...4].map(\.id)))
        pane.selectRange(to: 1, from: 4, adding: false)
        XCTAssertEqual(pane.selection, Set(rows[1...3].map(\.id)))
        pane.toggle(rows[6])
        pane.selectRange(to: 4, from: 6, adding: true)
        XCTAssertEqual(pane.selection, Set(rows[1...6].map(\.id)))
        pane.selectRange(to: 5, from: 4, adding: true)
        XCTAssertEqual(pane.selection, Set([1, 2, 3, 5, 6].map { rows[$0].id }))
        pane.deselectAll()
        pane.selectRange(to: 2, from: 0, adding: false)
        XCTAssertEqual(pane.selection, Set(rows[0...2].map(\.id)))
        ws.showHidden = true
        pane.selectRange(to: 3, from: 3, adding: false)
        XCTAssertEqual(pane.selection, [pane.visibleItems[3].id])
        let revision = pane.revision
        pane.selectRange(to: 999, from: 3, adding: false)
        XCTAssertEqual(pane.revision, revision)
    }

    func testWholeFolderPromptIsRequiredEveryTimeAndBoundToBothPanes() async throws {
        let ws = try await workspace()
        for mode in SyncMode.allCases {
            ws.preview(mode)
            let prompt = try XCTUnwrap(ws.folderPrompt)
            XCTAssertEqual(prompt.plan.scope, .folder)
            XCTAssertEqual(prompt.plan.mode, mode)
            XCTAssertTrue(ws.locked)
            XCTAssertFalse(ws.isWorking)
            XCTAssertTrue(ws.log.entries.isEmpty)
            ws.dismissFolderPrompt()
            ws.confirmFolder(prompt)
            XCTAssertTrue(ws.canPreview)
            XCTAssertNil(ws.review)
        }
        ws.preview(.update)
        let stale = try XCTUnwrap(ws.folderPrompt)
        ws.right.refresh()
        try await waitFor { ws.right.isReady }
        ws.confirmFolder(stale)
        XCTAssertNotNil(ws.error)
        XCTAssertNil(ws.review)
        XCTAssertFalse(ws.isWorking)
        ws.error = nil
        ws.left.selectAll()
        ws.preview(.update)
        XCTAssertNil(ws.folderPrompt)
        try await waitFor { !ws.isWorking }
        XCTAssertEqual(ws.review?.preview.plan.scope, .selection(["café"]))
        ws.dismissReview()
        XCTAssertEqual(ws.left.selection.count, 1)
    }

    func testVerifiedRightToLeftSyncClearsOnlySourceAndHonorsSavedPreference() async throws {
        let key = "PairSync.Selection.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        for keep in [false, true] {
            let ws = try await workspace(defaults: defaults)
            XCTAssertEqual(ws.keepSelection, keep)
            ws.left.selectAll()
            ws.right.selectAll()
            let left = ws.left.selection, right = ws.right.selection
            ws.preview(.update, direction: .rightToLeft)
            try await waitFor { !ws.isWorking }
            ws.apply(try XCTUnwrap(ws.review))
            try await waitFor { !ws.isWorking && ws.left.isReady }
            XCTAssertEqual(ws.status, "Sync completed")
            XCTAssertEqual(ws.left.selection, left)
            XCTAssertEqual(ws.right.selection, keep ? right : [])
            ws.preview(.update)
            if keep {
                try await waitFor { !ws.isWorking }
                XCTAssertEqual(ws.review?.preview.changes, [])
            } else {
                XCTAssertNotNil(ws.folderPrompt)
                ws.dismissFolderPrompt()
            }
            ws.keepSelection = true
        }
    }

    func testSparseCopiesDefaultOnAndOptOutPersistsThroughUndo() async throws {
        let key = "PairSync.Sparse.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let first = try await workspace(defaults: defaults)
        XCTAssertTrue(first.sparseFiles)
        first.sparseFiles = false
        first.stop()
        let ws = try await workspace(defaults: defaults)
        defer { ws.stop() }
        XCTAssertFalse(ws.sparseFiles)
        ws.left.selectAll()
        ws.preview(.update)
        try await waitFor { !ws.isWorking }
        let review = try XCTUnwrap(ws.review)
        for dryRun in [true, false] {
            XCTAssertFalse(review.preview.plan.command(dryRun: dryRun).arguments.contains("-S"))
        }
        ws.apply(review)
        try await waitFor { !ws.isWorking && ws.right.isReady }
        XCTAssertTrue(ws.hasUndo)
        ws.undoLastSync()
        try await waitFor { !ws.isWorking }
        let undo = try XCTUnwrap(ws.review)
        XCTAssertFalse(undo.preview.plan.sparseFiles)
        ws.dismissReview()
        ws.sparseFiles = true
        ws.undoLastSync()
        try await waitFor { !ws.isWorking }
        let sparse = try XCTUnwrap(ws.review)
        XCTAssertTrue(sparse.preview.plan.command(dryRun: false).arguments.contains("-S"))
    }

    func testSelectedItemsSurviveCancellationAndPartialSync() async throws {
        let ws = try await workspace()
        let blocked = ws.left.path + "/unreadable"
        try write(blocked, "incomplete")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: blocked)
        ws.left.refresh()
        try await waitFor { ws.left.isReady }
        ws.left.selectAll()
        let original = ws.left.selection
        XCTAssertEqual(original.count, 2)
        for cancel in [true, false] {
            ws.preview(.update)
            try await waitFor { !ws.isWorking }
            ws.apply(try XCTUnwrap(ws.review))
            if cancel { ws.cancel() }
            try await waitFor { !ws.isWorking && ws.right.isReady }
            XCTAssertTrue(ws.status.contains(cancel ? "Cancelled" : "Partial"), ws.status)
            XCTAssertEqual(ws.left.selection, original)
        }
    }

    func testFailedOrPendingSSHNeverTargetsLocalFolder() async throws {
        let ws = try await workspace()
        let original = ws.right.endpoint
        ws.right.beginConnection()
        ws.preview(.mirror)
        XCTAssertFalse(ws.canPreview)
        ws.right.hostInput = "-invalid"
        ws.right.connect()
        XCTAssertEqual(ws.right.connectError?.reason, .address)
        ws.right.hostInput = "valid"
        XCTAssertNil(ws.right.connectError)
        ws.preview(.update, direction: .rightToLeft)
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
        ws.preview(.update)
        ws.confirmFolder(try XCTUnwrap(ws.folderPrompt))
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
        ws.preview(.mirror)
        ws.confirmFolder(try XCTUnwrap(ws.folderPrompt))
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
        ws.preview(.mirror)
        ws.confirmFolder(try XCTUnwrap(ws.folderPrompt))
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
        ws.preview(.mirror)
        ws.confirmFolder(try XCTUnwrap(ws.folderPrompt))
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
        ws.preview(.update)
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
        ws.preview(.mirror, direction: .rightToLeft)
        let prompt = try XCTUnwrap(ws.folderPrompt)
        XCTAssertEqual(prompt.plan.source, ws.right.endpoint)
        XCTAssertEqual(prompt.plan.destination, ws.left.endpoint)
        XCTAssertFalse(ws.isWorking)
        ws.confirmFolder(prompt)
        ws.preview(.update, direction: .leftToRight)
        try await waitFor { !ws.isWorking }
        let review = try XCTUnwrap(ws.review, ws.error ?? "")
        XCTAssertEqual(review.preview.plan.direction, .rightToLeft)
        XCTAssertEqual(review.preview.plan.mode, .mirror)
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

    func testSelectedMirrorRequiresConfirmationAndKeepsOtherFiles() async throws {
        let ws = try await workspace()
        ws.left.selectAll()
        ws.preview(.mirror)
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
        XCTAssertTrue(ws.log.entries.contains { $0.message.hasPrefix("$ ") && $0.message.contains(" -S ") })
        XCTAssertEqual(ws.log.entries.last?.message, "✓ Sync completed")
        XCTAssertTrue(ws.left.selection.isEmpty)
        XCTAssertTrue(ws.left.selectionNeedsReview)
        XCTAssertThrowsError(try ws.left.scope(), "Clearing the checks must not select the entire folder")
    }

    func testRefreshInvalidatesConfirmationEvenAtSamePath() async throws {
        let ws = try await workspace()
        ws.preview(.mirror)
        ws.confirmFolder(try XCTUnwrap(ws.folderPrompt))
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
        ws.preview(.mirror)
        ws.confirmFolder(try XCTUnwrap(ws.folderPrompt))
        ws.cancel()
        XCTAssertEqual(ws.activity, .stopping)
        ws.preview(.update)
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
