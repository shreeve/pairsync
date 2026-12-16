import XCTest
@testable import PairSync

@MainActor
final class CommandTests: XCTestCase {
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
        let command = Command("/bin/sh", ["-c", #"echo $$ > "$1"; exec /bin/sleep 15"#, "sh", pidFile])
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
        let script = #"trap '' TERM; echo $$ > "$1"; exec /bin/sleep 15"#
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
