import XCTest
@testable import PairSync

@MainActor
final class CommandTests: XCTestCase {
    func testCompactTransferUnits() {
        XCTAssertEqual(Units.scale(0), "0B")
        XCTAssertEqual(Units.scale(931_000_000), "931MB")
        XCTAssertEqual(Units.scale(93_000_000), "93MB")
        XCTAssertEqual(Units.scale(9_300_000), "9.3MB")
        XCTAssertEqual(Units.scale(900_000), "900kB")
        XCTAssertEqual(Units.scale(999_499), "999kB")
        XCTAssertEqual(Units.scale(999_500), "1.0MB")
        XCTAssertEqual(Units.scale(9_950_000), "10MB")
        XCTAssertEqual(Units.scale(13_200_000_000, unit: "B/s"), "13.2GB/s")
        XCTAssertEqual(Units.scale(Double(Int64.max)), "9.2EB")
        XCTAssertEqual(Units.scale(.infinity), "—")
    }

    func testProgressAcceptsRsyncWithExplicitByteSuffix() throws {
        let line = "  2572173305B  13%  52282053B/s   0:00:31"
        let sample = try XCTUnwrap(RsyncProgress(line))
        XCTAssertEqual(sample.bytes, 2_572_173_305)
        var progress = TransferProgress(total: 19_260_000_000)
        progress.update(bytes: sample.bytes, item: "Movie.mov", sample: sample)
        XCTAssertEqual(progress.label, "2.6GB of 19GB  ·  13%  ·  52.3MB/s  ·  0:00:31")
        XCTAssertEqual(progress.item, "Movie.mov")
        XCTAssertEqual(RsyncProgress("7500000000 24% 500.00MB/s 0:00:15 (xfr#1)")?.rate, 500_000_000)
        XCTAssertNil(RsyncProgress("25MB  13%  52282053B/s   0:00:31")?.bytes)
    }

    func testProgressUsesByteCountsInsteadOfRsyncPercent() throws {
        var progress = TransferProgress(total: 15_000_000_000)
        XCTAssertNil(progress.fraction)
        let value = RsyncProgress("  7500000000  24%   500.00MB/s   0:00:15")?.bytes
        progress.update(bytes: value, item: "Movie.mov")
        XCTAssertEqual(progress.fraction, 0.5)
        XCTAssertTrue(progress.label.contains("50%"))
        progress.update(bytes: 0, item: nil)
        XCTAssertEqual(progress.completed, 7_500_000_000)
        XCTAssertEqual(progress.item, "Movie.mov")
        progress.update(bytes: 15_000_000_100, item: nil)
        XCTAssertEqual(progress.fraction, 1)
        XCTAssertNil(TransferProgress(total: 0).fraction)
        XCTAssertNil(RsyncProgress("PS|>f+++++++++|10|time|999 50% movie.mp4")?.bytes)
        XCTAssertNil(RsyncProgress("15  120%  30.00MB/s   0:00:00")?.bytes)
        XCTAssertNil(RsyncProgress("15  50%  report.txt")?.bytes)
        XCTAssertNil(RsyncProgress("-1  20%  30.00MB/s   0:00:00")?.bytes)
    }

    func testStagingRateUsesCumulativeBytesAndElapsedTime() {
        var progress = TransferProgress(total: 500_000_000)
        let start = ContinuousClock.now
        progress.stage(bytes: 0, name: "new", now: start)
        XCTAssertNil(progress.stagingRate)
        progress.stage(bytes: 250_000_000, name: "new", now: start + .seconds(2))
        XCTAssertEqual(progress.fraction, 0.5)
        XCTAssertEqual(progress.stagingRate, "125MB/s")
    }

    func testLiveBytesArriveDuringOneLargeFile() async throws {
        try requireTools()
        let root = try temporaryDirectory()
        let source = root + "/movie.bin", target = root + "/destination.bin"
        let payload = Data(repeating: 0x3a, count: 2_800_000)
        try payload.write(to: URL(fileURLWithPath: source))
        let command = Command(rsyncTool, RsyncProgress.options + ["--bwlimit=1000", source, target])
        let log = TransferLog()
        let task = Task {
            try await command.run { lines, error in
                await log.append(lines, isError: error)
            }
        }
        defer { task.cancel() }
        try await waitFor {
            log.entries.contains { entry in
                guard let bytes = RsyncProgress(entry.message)?.bytes else { return false }
                return bytes > 0 && bytes < payload.count
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target))
        let result = try await task.value
        XCTAssertEqual(result.status, 0, result.err)
        XCTAssertEqual(log.entries.compactMap { RsyncProgress($0.message)?.bytes }.last, Int64(payload.count))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: target)), payload)
    }

    func testStreamingCarriageReturnsKeepProgressSeparateFromFileNames() async throws {
        let script = #"printf 'folder\n\r  400  40%%\r  900  90%%\r\ncaf\303\251\n'"#
        let command = Command("/bin/sh", ["-c", script])
        let captured = try await command.run()
        XCTAssertEqual(captured.out, "folder\n\r  400  40%\r  900  90%\r\ncafé\n")
        let log = TransferLog()
        _ = try await command.run { lines, isError in
            await log.append(lines, isError: isError)
        }
        XCTAssertEqual(log.entries.map(\.message), ["folder", "  400  40%", "  900  90%", "café"])
    }

    func testBothPipesAndUnterminatedUTF8() async throws {
        let script = #"""
        i=0
        while [ "$i" -lt 5000 ]; do
            echo "stdout containing several bytes $i"
            echo "stderr containing several bytes $i" >&2
            i=$((i+1))
        done
        printf 'caf\303'
        sleep 0.05
        printf '\251'
        """#
        let command = Command("/bin/sh", ["-c", script])
        let captured = try await command.run()
        XCTAssertEqual(captured.status, 0)
        XCTAssertTrue(captured.out.hasSuffix("café"))
        XCTAssertTrue(captured.err.hasSuffix("4999\n"))
        let log = TransferLog()
        let streamed = try await command.run { lines, isError in
            await log.append(lines, isError: isError)
        }
        XCTAssertEqual(streamed.status, 0)
        XCTAssertEqual(log.entries.count + log.omitted, 10_001)
        XCTAssertLessThanOrEqual(log.entries.count, 10_000)
        XCTAssertEqual(log.entries.last(where: { !$0.isError })?.message, "café")
        XCTAssertEqual(log.entries.last(where: \.isError)?.message, "stderr containing several bytes 4999")
        log.clear()
        XCTAssertTrue(log.entries.isEmpty)
        XCTAssertEqual(log.omitted, 0)
    }

    func testCancellationStopsTheChildAndWaitsForExit() async throws {
        let root = try temporaryDirectory()
        let pidFile = root + "/pid"
        let command = Command("/bin/sh", ["-c", #"echo $$ > "$1.tmp" && /bin/mv "$1.tmp" "$1" && exec /bin/sleep 15"#, "sh", pidFile])
        let task = Task { try await command.run() }
        defer { task.cancel() }
        try await waitFor { FileManager.default.fileExists(atPath: pidFile) }
        let pid = try XCTUnwrap(Int32(try String(contentsOfFile: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        let start = ContinuousClock.now
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("A cancelled child shouldn't succeed")
        } catch is CancellationError {}
        XCTAssertLessThan(start.duration(to: .now), .seconds(3))
        XCTAssertEqual(kill(pid, 0), -1)
        XCTAssertEqual(errno, ESRCH)
    }

    func testInvalidLaunchAndOversizedArgumentsAreErrors() async throws {
        for command in [Command("/missing-\(UUID())", []), Command("/bin/echo", Array(repeating: "a", count: 10_000))] {
            do {
                _ = try await command.run()
                XCTFail("Expected a launch error")
            } catch {
                XCTAssertFalse(error.localizedDescription.isEmpty)
            }
        }
        let result = try await Command("/bin/sh", ["-c", "echo failure >&2; exit 23"]).run()
        XCTAssertEqual(result.status, 23)
        XCTAssertEqual(result.failure, "failure")
    }

    func testCancelWhileRsyncIsStreamingPreservesPreviousFile() async throws {
        try requireTools()
        let root = try temporaryDirectory()
        let source = root + "/large"
        let destination = root + "/previous"
        try Data(repeating: 0x41, count: 2_000_000).write(to: URL(fileURLWithPath: source))
        try write(destination, "original")
        let command = Command(rsyncTool, [
            "-ai", "--outbuf=L", "--bwlimit=128", source, destination
        ])
        let log = TransferLog()
        let task = Task {
            try await command.run { lines, isError in
                await log.append(lines, isError: isError)
            }
        }
        defer { task.cancel() }
        try await waitFor { log.entries.contains { !$0.isError } }
        let start = ContinuousClock.now
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("A stopped transfer must report cancellation")
        } catch is CancellationError {}
        XCTAssertLessThan(start.duration(to: .now), .seconds(4))
        XCTAssertEqual(try String(contentsOfFile: destination, encoding: .utf8), "original")
        // A local rsync receiver can finish its temporary-file cleanup just
        // after the sender exits. Only observe it, never delete matching names.
        try await waitFor(seconds: 3) {
            (try? FileManager.default.contentsOfDirectory(atPath: root).sorted()) == ["large", "previous"]
        }
    }

    func testEarlyExitWithLargeInput() async throws {
        let result = try await Command("/usr/bin/true", [], input: Data(repeating: 65, count: 1_500_000)).run()
        XCTAssertEqual(result.status, 0)
    }

    func testPrivateManifestLivesOnlyForTheChildProcess() async throws {
        let contents = Data("./#name\0./line\nbreak\0".utf8)
        let command = Command("/usr/bin/stat", [], fileArgument: ("", contents))
        let stat = try await command.run().output().trimmingCharacters(in: .newlines)
        XCTAssertTrue(stat.contains(" -rw------- "))
        let path = try XCTUnwrap(stat.range(of: NSTemporaryDirectory()))
        XCTAssertFalse(FileManager.default.fileExists(atPath: String(stat[path.lowerBound...])))

        let copy = Command("/bin/cat", ["-"], input: Data("stdin".utf8), fileArgument: ("", contents))
        let result = try await copy.run().output()
        XCTAssertEqual(Data(result.utf8), contents + Data("stdin".utf8))
    }

    func testCancellationStopsAHelperHoldingThePipeAfterParentExit() async throws {
        let root = try temporaryDirectory()
        let script = #"sleep 12 & echo $$ > "$1"; sleep 0.1; exit 0"#
        let command = Command("/bin/sh", ["-c", script, "sh", root + "/pid"])
        let task = Task { try await command.run() }
        defer { task.cancel() }
        try await waitFor {
            guard let text = try? String(contentsOfFile: root + "/pid", encoding: .utf8),
                  let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
            return kill(pid, 0) == -1 && errno == ESRCH
        }
        let start = ContinuousClock.now
        task.cancel()
        do { _ = try await task.value; XCTFail("A cancelled command succeeded") } catch is CancellationError {}
        XCTAssertLessThan(start.duration(to: .now), .seconds(2))
    }

    func testCancellationEscalatesWhenChildIgnoresTermination() async throws {
        let root = try temporaryDirectory()
        let script = #"trap '' TERM; echo $$ > "$1.tmp" && /bin/mv "$1.tmp" "$1" && exec /bin/sleep 15"#
        let command = Command("/bin/sh", ["-c", script, "sh", root + "/pid"])
        let task = Task { try await command.run() }
        defer { task.cancel() }
        try await waitFor { FileManager.default.fileExists(atPath: root + "/pid") }
        let start = ContinuousClock.now
        task.cancel()
        do { _ = try await task.value; XCTFail("A cancelled command succeeded") } catch is CancellationError {}
        XCTAssertLessThan(start.duration(to: .now), .seconds(5))
    }

    func testRapidExitsAlwaysDeliverStatus() async throws {
        for _ in 0..<40 {
            async let first = Command("/usr/bin/true", []).run()
            async let second = Command("/usr/bin/false", []).run()
            let statuses = try await [first.status, second.status]
            XCTAssertEqual(statuses, [0, 1])
        }
    }
}

extension XCTestCase {
    @MainActor
    func waitFor(seconds: Int = 10, _ condition: @escaping @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw UserError("Timed out waiting for state change.") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
