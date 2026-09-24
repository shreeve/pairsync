import Foundation

// MARK: - RemoteFileSystemManager (SFTP)

class RemoteFileSystemManager {
    let host: String
    var remoteRsyncPath: String?

    init(host: String) {
        self.host = host
    }

    /// Detect the best rsync path on the remote machine
    func detectRsyncPath() async -> String? {
        let candidates = [
            "/opt/homebrew/bin/rsync",  // macOS Apple Silicon
            "/usr/local/bin/rsync",      // macOS Intel / Linux custom
            "/usr/bin/rsync"             // System default
        ]

        for candidate in candidates {
            if await testRemoteRsync(path: candidate) {
                remoteRsyncPath = candidate
                return candidate
            }
        }
        return nil
    }

    private func testRemoteRsync(path: String) async -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = [host, "\(path) --version"]

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        do {
            try process.run()
            process.waitUntilExit()

            if process.terminationStatus == 0 {
                let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: outputData, encoding: .utf8) ?? ""
                // Check it's actually rsync (not openrsync which may lack --info)
                return output.contains("rsync  version 3") || output.contains("rsync version 3")
            }
            return false
        } catch {
            return false
        }
    }

    func loadDirectory(at path: String) async -> [FileItem] {
        // Use sftp in batch mode to list directory
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sftp")
        process.arguments = ["-b", "-", host]

        let inputPipe = Pipe()
        let outputPipe = Pipe()
        let errorPipe = Pipe()

        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        // SFTP commands: cd to path, then list with details
        let commands = "cd \"\(path)\"\nls -la\n"

        do {
            try process.run()
            inputPipe.fileHandleForWriting.write(commands.data(using: .utf8)!)
            inputPipe.fileHandleForWriting.closeFile()

            process.waitUntilExit()

            let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
            guard let output = String(data: outputData, encoding: .utf8) else { return [] }

            return parseLsOutput(output, basePath: path)
        } catch {
            return []
        }
    }

    private func parseLsOutput(_ output: String, basePath: String) -> [FileItem] {
        var items: [FileItem] = []
        let lines = output.components(separatedBy: .newlines)

        for line in lines {
            // Skip empty lines, headers, and . / .. entries
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("sftp>") || trimmed.hasPrefix("total") { continue }
            if trimmed.hasSuffix(" .") || trimmed.hasSuffix(" ..") { continue }

            // Parse ls -la output: drwxr-xr-x  5 user group  160 Jan  1 12:00 filename
            let parts = trimmed.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 9 else { continue }

            let permissions = String(parts[0])
            let isDirectory = permissions.hasPrefix("d")
            let size = Int64(parts[4]) ?? 0
            let name = parts[8...].joined(separator: " ")

            // Skip hidden files
            if name.hasPrefix(".") { continue }

            // Parse date (approximate - ls format varies)
            let dateStr = "\(parts[5]) \(parts[6]) \(parts[7])"
            let dateFormatter = DateFormatter()
            dateFormatter.dateFormat = "MMM d HH:mm"
            let date = dateFormatter.date(from: dateStr)

            let fullPath = basePath.hasSuffix("/") ? basePath + name : basePath + "/" + name
            let url = URL(fileURLWithPath: fullPath)

            items.append(FileItem(
                url: url,
                name: name,
                isDirectory: isDirectory,
                size: size,
                modificationDate: date
            ))
        }

        return items.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    func testConnection() async -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sftp")
        process.arguments = ["-b", "-", host]

        let inputPipe = Pipe()
        let outputPipe = Pipe()
        let errorPipe = Pipe()

        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        do {
            try process.run()
            inputPipe.fileHandleForWriting.write("pwd\nquit\n".data(using: .utf8)!)
            inputPipe.fileHandleForWriting.closeFile()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    func getHomeDirectory() async -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sftp")
        process.arguments = ["-b", "-", host]

        let inputPipe = Pipe()
        let outputPipe = Pipe()

        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = Pipe()

        do {
            try process.run()
            inputPipe.fileHandleForWriting.write("pwd\nquit\n".data(using: .utf8)!)
            inputPipe.fileHandleForWriting.closeFile()
            process.waitUntilExit()

            let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
            guard let output = String(data: outputData, encoding: .utf8) else { return nil }

            // Parse: Remote working directory: /home/user
            for line in output.components(separatedBy: .newlines) {
                if line.contains("working directory:") {
                    let parts = line.components(separatedBy: ":")
                    if parts.count >= 2 {
                        return parts[1].trimmingCharacters(in: .whitespaces)
                    }
                }
            }
            return nil
        } catch {
            return nil
        }
    }
}
