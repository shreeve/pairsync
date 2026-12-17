import Foundation

/// Explain transport failures separately from remote command or filesystem errors.
/// Keep SSH's actual diagnostic available without putting a multiline banner in the pane.
struct SSHConnectionIssue: LocalizedError, Equatable, Sendable {
    enum Reason: Sendable {
        case address, name, unknownKey, changedKey, login, refused, unreachable, disconnected, other
    }

    let reason: Reason
    let host: String
    let detail: String

    init(reason: Reason, host: String = "", detail: String = "") {
        self.reason = reason
        self.host = host
        self.detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    init?(host: String, diagnostic: String) {
        let text = diagnostic.lowercased()
        let reason: Reason
        // A changed identity also ends with "Host key verification failed".
        if text.contains("remote host identification has changed") || (text.contains("offending ") && text.contains("host key"))
            || text.contains("revoked host key") || text.contains("possible dns spoofing") {
            reason = .changedKey
        } else if text.contains("could not resolve hostname") || text.contains("name or service not known")
                    || text.contains("nodename nor servname provided") {
            reason = .name
        } else if text.contains("host key verification failed") || text.contains("host key is known for") {
            reason = .unknownKey
        } else if text.contains(/permission denied \([a-z]/) || text.contains("too many authentication failures")
                    || text.contains("no supported authentication methods") {
            reason = .login
        } else if text.contains("connection refused") {
            reason = .refused
        } else if text.contains("timed out") || text.contains("no route to host") || text.contains("network is unreachable") {
            reason = .unreachable
        } else if text.contains("connection reset by") || text.contains("connection closed by")
                    || text.contains("broken pipe") {
            reason = .disconnected
        } else {
            return nil
        }
        self.init(reason: reason, host: host, detail: diagnostic)
    }

    /// Retry only a lookup of the host the user entered. An SSH alias can
    /// point to another hostname, and a jump host can fail its own lookup.
    var localRetryName: String? {
        guard reason == .name, let label = host.split(separator: "@").last,
              label.utf8.count <= 63, label.lowercased() != "localhost",
              !label.allSatisfy(\.isNumber),
              label.wholeMatch(of: /[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?/) != nil,
              !detail.contains(where: \.isNewline),
              detail.lowercased().hasPrefix("ssh: could not resolve hostname \(label.lowercased()):") else {
            return nil
        }
        return host + ".local"
    }

    var title: String {
        switch reason {
        case .address: "Check the SSH address"
        case .name: "Can’t find \(host)"
        case .unknownKey: "Verify the identity of \(host)"
        case .changedKey: "The identity of \(host) may have changed"
        case .login: "SSH login failed for \(host)"
        case .refused: "\(host) refused the connection"
        case .unreachable: "Can’t reach \(host)"
        case .disconnected: "Lost the connection to \(host)"
        case .other: "Couldn’t connect to \(host)"
        }
    }

    var guidance: String {
        switch reason {
        case .address:
            "Enter a hostname, user@host or SSH alias. Put custom ports in your SSH configuration."
        case .name:
            "Check the spelling and network. On the other Mac, find the local hostname in System Settings → General → Sharing."
        case .unknownKey:
            "Run ssh \(host) in Terminal. Verify the fingerprint with the host owner before trusting it, then retry."
        case .changedKey:
            "Stop and verify the new fingerprint with the host owner. A different computer may be answering."
        case .login:
            "Check the username and authorized SSH key. PairSync needs a login that works without a password prompt."
        case .refused:
            "On the other Mac, check System Settings → General → Sharing → Remote Login. Check the SSH port too."
        case .unreachable:
            "Make sure the other computer is awake and reachable on your network or VPN."
        case .disconnected:
            "Check the network and retry. If a transfer was running, review the destination before syncing again."
        case .other:
            "Check the SSH details and try the same host in Terminal."
        }
    }

    var errorDescription: String? { "\(title). \(guidance)" }
}

extension ToolResult {
    func sshOutput(for host: String, connecting: Bool = false) throws -> String {
        if status != 0 {
            if let issue = SSHConnectionIssue(host: host, diagnostic: err) { throw issue }
            if connecting {
                throw SSHConnectionIssue(reason: .other, host: host, detail: err.isEmpty ? failure : err)
            }
        }
        return try output()
    }
}
