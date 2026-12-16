import Foundation
import Synchronization

/// A range-only SFTP v3 client. Independent SSH clients require a known
/// host key and use the same identity configuration. Each client has its own
/// bounded queue of 64 KiB requests.
/// The server never supplies a path, offset, allocation size or local file mode.
enum SFTP {
    private static let block = 64 * 1024
    private static let failed = UserError("The SFTP stream stopped or returned an invalid reply.")

    struct File: Sendable {
        let local: String
        let remote: String
        let upload: Bool
        let size: Int64
        let localID: String
        let sparse: Bool
    }

    /// Share the work dynamically. A slow channel can't strand its whole quarter
    /// of the file. Never hand out the same range twice, even after an error.
    private final class Ranges: Sendable {
        let next = Mutex<Int64>(0)
        let finished = Mutex<Int64>(0)
        let size: Int64
        init(_ size: Int64) { self.size = size }

        func take() -> Range<Int64>? {
            next.withLock { offset in
                guard offset < size else { return nil }
                let start = offset
                offset += min(size - offset, Int64(block))
                return start..<offset
            }
        }
    }

    static func copy(_ file: File, host: RemoteHost, channels: Int,
                     progress: @escaping @Sendable (Int64) async -> Void) async throws {
        let ranges = Ranges(file.size)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<channels {
                group.addTask { try await channel(file, host: host, ranges: ranges) }
            }
            let monitor = Task {
                while !Task.isCancelled {
                    let bytes = ranges.finished.withLock { $0 }
                    if bytes < file.size { await progress(bytes) }
                    try await Task.sleep(for: .milliseconds(100))
                }
            }
            do {
                while let _ = try await group.next() {}
            } catch {
                group.cancelAll()
                monitor.cancel()
                _ = await monitor.result
                throw error
            }
            monitor.cancel()
            _ = await monitor.result
            try Task.checkCancellation()
            guard ranges.finished.withLock({ $0 }) == file.size else { throw failed }
        }
        await progress(file.size)
    }

    /// Use a full-duplex socket so cancellation can interrupt blocked reads AND
    /// writes without closing a descriptor that another worker might reuse.
    private static func channel(_ file: File, host: RemoteHost, ranges: Ranges) async throws {
        var pair = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw failed }
        let fd = pair[0], child = FileHandle(fileDescriptor: pair[1], closeOnDealloc: true)
        defer { close(fd) }
        var yes: Int32 = 1, timeout = timeval(tv_sec: 30, tv_usec: 0)
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4) == 0,
              setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0
        else { throw failed }
        let ssh = Process()
        ssh.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        // Separate TCP streams also spread encryption across cores. Never
        // prompt or accept a new key on a background connection.
        ssh.arguments = ["-o", "ControlPath=none", "-o", "ControlMaster=no", "-o", "StrictHostKeyChecking=yes"]
            + host.ssh.options + ["-s", "--", host.name, "sftp"]
        ssh.standardInput = child
        ssh.standardOutput = child
        ssh.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        try ssh.run()
        try child.close()
        defer {
            shutdown(fd, SHUT_RDWR)
            if ssh.isRunning { ssh.terminate() }
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                // Never block Swift's cooperative pool on disk or the network.
                DispatchQueue.global(qos: .userInitiated).async {
                    done.resume(with: Result { try transfer(file, socket: fd, ranges: ranges) })
                }
            }
        } onCancel: { shutdown(fd, SHUT_RDWR) }
    }

    private static func transfer(_ file: File, socket: Int32, ranges: Ranges) throws {
        let local = open(file.local, (file.upload ? O_RDONLY : O_WRONLY) | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard local >= 0 else { throw failed }
        defer { close(local) }
        var info = stat()
        guard fstat(local, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size == file.size, "\(info.st_dev):\(info.st_ino)" == file.localID else { throw failed }

        var stream = Stream(socket: socket)
        try stream.send(type: 1, id: 3) // INIT, version 3
        _ = try stream.reply(type: 2, id: 3)
        try stream.send(type: 3, id: 1) { // OPEN without create or truncate
            $0.blob(Data(file.remote.utf8))
            $0.word(file.upload ? 2 : 1)
            $0.word(0)
        }
        let handle = try stream.reply(type: 102, id: 1)
        guard !handle.isEmpty, handle.count <= 256 else { throw failed }
        var pending = [UInt32: Range<Int64>]()
        var id: UInt32 = 1
        while true {
            while pending.count < 32, let range = ranges.take() {
                id &+= 1
                var bytes = Data()
                if file.upload {
                    bytes = Data(count: range.count)
                    let count = bytes.withUnsafeMutableBytes { pread(local, $0.baseAddress, $0.count, range.lowerBound) }
                    guard count == range.count else { throw failed }
                    if file.sparse && bytes.isZero {
                        ranges.finished.withLock { $0 += Int64(range.count) }
                        continue
                    }
                }
                try stream.send(type: file.upload ? 6 : 5, id: id) { // WRITE or READ
                    $0.blob(handle)
                    $0.word(UInt32(range.lowerBound >> 32))
                    $0.word(UInt32(truncatingIfNeeded: range.lowerBound))
                    if file.upload { $0.blob(bytes) } else { $0.word(UInt32(range.count)) }
                }
                pending[id] = range
            }
            guard !pending.isEmpty else { break }
            let payload = try stream.reply(type: file.upload ? 101 : 103)
            guard let range = pending.removeValue(forKey: stream.lastID) else { throw failed }
            if !file.upload {
                guard payload.count == range.count else { throw failed }
                if !file.sparse || !payload.isZero {
                    let count = payload.withUnsafeBytes { pwrite(local, $0.baseAddress, $0.count, range.lowerBound) }
                    guard count == range.count else { throw failed }
                }
            }
            ranges.finished.withLock { $0 += Int64(range.count) }
        }
        try stream.send(type: 4, id: id &+ 1) { $0.blob(handle) }
        _ = try stream.reply(type: 101, id: id &+ 1) // CLOSE may report a delayed write failure
    }

    private struct Stream {
        let socket: Int32
        var lastID: UInt32 = 0

        func send(type: UInt8, id: UInt32, body: (inout Data) -> Void = { _ in }) throws {
            var packet = Data([0, 0, 0, 0, type])
            packet.word(id)
            body(&packet)
            var size = UInt32(packet.count - 4).bigEndian
            withUnsafeBytes(of: &size) { packet.replaceSubrange(0..<4, with: $0) }
            try packet.withUnsafeBytes { bytes in
                var start = 0
                while start < bytes.count {
                    let sent = write(socket, bytes.baseAddress! + start, bytes.count - start)
                    guard sent > 0 else { throw failed }
                    start += sent
                }
            }
        }

        func readExactly(_ count: Int) throws -> Data {
            var data = Data(count: count)
            try data.withUnsafeMutableBytes { bytes in
                var start = 0
                while start < count {
                    let n = read(socket, bytes.baseAddress! + start, count - start)
                    guard n > 0 else { throw failed }
                    start += n
                }
            }
            return data
        }

        mutating func reply(type: UInt8, id: UInt32? = nil) throws -> Data {
            let count = Int(try readExactly(4).number(at: 0))
            guard (5...262144).contains(count) else { throw failed }
            let packet = try readExactly(count)
            lastID = packet.number(at: 1)
            guard packet.first == type, id == nil || lastID == id else { throw failed }
            if type == 2 { return Data() }
            guard count >= 9 else { throw failed }
            let value = packet.number(at: 5)
            if type == 101 {
                guard value == 0 else { throw failed }
                return Data()
            }
            guard value == count - 9 else { throw failed }
            return packet.dropFirst(9)
        }
    }
}

private extension Data {
    mutating func word(_ value: UInt32) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
    mutating func blob(_ value: Data) {
        word(UInt32(value.count))
        append(value)
    }
    func number(at offset: Int) -> UInt32 {
        withUnsafeBytes { UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
    }
    var isZero: Bool { first == 0 && allSatisfy { $0 == 0 } }
}
