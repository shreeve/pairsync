import Foundation

/// The local client's progress2 byte counter covers all transferred files.
/// Its percentage can include unchanged files, so use the reviewed total.
struct RsyncProgress: Sendable {
    static let options = ["--info=progress2", "--no-human-readable", "--outbuf=L"]

    // Older local rsync 3 builds can still sync with an indeterminate indicator.
    static let supported = Task {
        let probe = Command(rsyncTool, options + ["--version"])
        return (try? await probe.run().status) == 0
    }

    let bytes: Int64
    let rate: Double?
    let time: String?

    init?(_ line: String) {
        let columns = line.split(whereSeparator: \.isWhitespace)
        guard columns.count >= 4, columns[1].last == "%", columns[2].hasSuffix("/s"),
              let percent = Int(columns[1].dropLast()), (0...100).contains(percent) else { return nil }
        // Some clients append B even with --no-human-readable. A scaled
        // counter (e.g. 2MB) cannot supply an exact byte count.
        let counter = columns[0]
        guard let bytes = Int64(counter.last == "B" ? counter.dropLast() : counter), bytes >= 0 else { return nil }
        self.bytes = bytes
        let speed = columns[2].dropLast(2)
        let number = speed.prefix { $0.isNumber || $0 == "." }
        let suffix = speed.dropFirst(number.count)
        if let value = Double(number), let index = Units.prefixes.firstIndex(where: { suffix == $0 + "B" }) {
            rate = value * pow(1000, Double(index))
        } else {
            rate = nil
        }
        let clock = columns[3]
        time = clock.contains(":") && clock.allSatisfy { $0.isNumber || $0 == ":" } ? String(clock) : nil
    }
}

/// Decode rsync's octal byte escapes. Never substitute a replacement character
/// for a path we may subsequently sync or delete.
func rsyncName(_ text: Substring, legacyDeletion: Bool = false) throws -> String {
    guard text.contains("\\#") else { return String(text) }
    // A legacy receiver escapes a deletion before the client escapes its
    // message. The intermediate bytes may split a multibyte UTF-8 scalar.
    var bytes = unescape(text.utf8)
    if legacyDeletion { bytes = unescape(bytes) }
    guard let name = String(bytes: bytes, encoding: .utf8) else {
        throw UserError("rsync reported a filename that can't be represented in UTF-8.")
    }
    return name
}

private func unescape(_ input: some Collection<UInt8>) -> [UInt8] {
    var bytes: [UInt8] = []
    var rest = input[...]
    while let byte = rest.first {
        if byte == 92, rest.dropFirst().first == 35 {
            let digits = rest.dropFirst(2).prefix(3)
            if digits.count == 3, digits.allSatisfy({ (48...55).contains($0) }),
               let value = UInt8(String(decoding: digits, as: UTF8.self), radix: 8) {
                bytes.append(value)
                rest = rest.dropFirst(5)
                continue
            }
        }
        bytes.append(byte)
        rest = rest.dropFirst()
    }
    return bytes
}

extension RemoteHost {
    /// The name starts after four columns and exactly one space. Additional
    /// spaces belong to the filename, including leading and trailing spaces.
    static func parseListing(_ output: String, in dir: String) throws -> [FileItem] {
        var items: [FileItem] = []
        var seen = Set<String>()
        // Bulk copies often share a timestamp. Bound this cache to one listing
        // so a later refresh always reads the current metadata.
        var dates: [String: Date] = [:]
        for line in output.split(separator: "\n") {
            let columns = line.utf8.split(separator: 32, maxSplits: 4)
            let fields = columns.prefix(4).map { String(decoding: $0, as: UTF8.self) }
            guard fields.count == 4, columns[3].endIndex < line.endIndex,
                  fields[0].count >= 10, let kind = fields[0].first,
                  "-dlbcps".contains(kind), let size = Int64(fields[1]) else {
                throw UserError("Unexpected directory listing from rsync. \(line.prefix(160))")
            }
            let rawName = String(decoding: line.utf8[columns[3].endIndex...].dropFirst(), as: UTF8.self)
            let name = try rsyncName(rawName[...])
            if name == "." { continue }
            guard name.isItemName, seen.insert(name).inserted else {
                throw UserError("The remote listing contains an invalid or ambiguous filename.")
            }
            let stamp = "\(fields[2]) \(fields[3])"
            let modified = dates[stamp] ?? dateFormat.date(from: stamp)
            if dates.count < 64 { dates[stamp] = modified }
            items.append(FileItem(path: dir.withSlash + name, name: name, isDirectory: kind == "d",
                                  isHidden: name.hasPrefix("."), size: size, modified: modified))
        }
        return items.sorted(by: FileItem.displayOrder)
    }

    private static let dateFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
        return formatter
    }()
}
