import Foundation

/// A route belongs to a single connection. Keep the original SSH name for
/// config matching, host key verification, display and recovery receipts.
struct ThunderboltRoute: Equatable, Sendable {
    let local: String
    let peer: String
    let hostKey: String
    let socket = "tb-" + UUID().uuidString

    var options: [String] {
        ["-o", "HostName=\(peer)", "-o", "HostKeyAlias=\(hostKey)",
         "-o", "BindAddress=\(local)", "-o", "StrictHostKeyChecking=yes"]
    }

    struct Bridge: Equatable, Sendable {
        let device: String
        let address: String
        private let ip: UInt32
        private let mask: UInt32

        init?(_ line: String) {
            let fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard fields.count == 3, fields[0].wholeMatch(of: /bridge[0-9]+/) != nil,
                  let ip = Self.ipv4(fields[1]), ip >> 24 != 0, ip >> 24 != 127, ip >> 24 < 224,
                  fields[2].hasPrefix("0x"), let mask = UInt32(fields[2].dropFirst(2), radix: 16),
                  mask != 0, (~mask &+ 1) & ~mask == 0, ip & ~mask != ~mask else { return nil }
            self.device = fields[0]
            self.address = fields[1]
            self.ip = ip
            self.mask = mask
        }

        static func ipv4(_ address: String) -> UInt32? {
            var value = in_addr()
            guard !address.utf8.contains(0), inet_pton(AF_INET, address, &value) == 1 else { return nil }
            return UInt32(bigEndian: value.s_addr)
        }

        func reaches(_ other: Bridge) -> Bool {
            let difference = ip ^ other.ip
            return difference != 0 && difference & (mask | other.mask) == 0
        }
    }

    // Ask each Mac for the actual hardware port. A bridge number or a
    // 169.254 address alone can also belong to unrelated network adapters.
    static let discovery = #"""
    export LC_ALL=C
    device=$(/usr/sbin/networksetup -listallhardwareports 2>/dev/null | /usr/bin/awk '
        $0 == "Hardware Port: Thunderbolt Bridge" { getline; if ($1 == "Device:") print $2; exit }
    ')
    [ -n "$device" ] || exit 1
    /sbin/ifconfig "$device" 2>/dev/null | /usr/bin/awk -v name="$device" '
        $1 == "inet" && $3 == "netmask" && !ip { ip=$2; mask=$4 }
        $1 == "status:" && $2 == "active" { active=1 }
        END { if (active && ip) print name, ip, mask; else exit 1 }
    '
    """#

    /// Respect deliberate SSH routing. Derive the lookup name from OpenSSH's
    /// effective configuration, including aliases that have a HostName entry.
    static func lookupName(config: String) -> String? {
        var values: [String: String] = [:]
        for line in config.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1)
            if parts.count == 2 { values[String(parts[0])] = String(parts[1]) }
        }
        guard values["port"] == "22", ["any", "inet"].contains(values["addressfamily"]),
              values["canonicalizehostname"] == "false",
              ["proxyjump", "proxycommand", "bindaddress", "bindinterface", "remotecommand"].allSatisfy({ values[$0] == nil }),
              let key = values["hostkeyalias"] ?? values["hostname"],
              key.wholeMatch(of: /[a-zA-Z0-9._-]+/) != nil else { return nil }
        return key
    }

    func confirms(_ answer: String, session: String, account: String, home: String) -> Bool {
        let fields = answer.components(separatedBy: "\0")
        guard fields.count == 4, fields[0] == session, fields[1] == account,
              fields[2].utf8.elementsEqual(home.utf8) else { return false }
        let endpoints = fields[3].split(separator: " ")
        return endpoints.count == 4 && endpoints[0] == local && endpoints[2] == peer && endpoints[3] == "22"
    }
}

extension RemoteHost {
    /// The original, authenticated connection stays available until the new
    /// route has passed every check. A slow or absent bridge is optional.
    func preferredSSH(session: String, home: String) async throws -> SSH? {
        guard !isThisMac, UUID(uuidString: session) != nil,
              let host = name.split(separator: "@").last,
              ThunderboltRoute.Bridge.ipv4(String(host)) == nil else { return nil }
        do {
            return try await withThrowingTaskGroup(of: SSH?.self) { group in
                group.addTask { try await self.probeBridge(session: session, home: home) }
                group.addTask {
                    try await Task.sleep(for: .seconds(4))
                    return nil
                }
                defer { group.cancelAll() }
                return try await group.next() ?? nil
            }
        } catch {
            try Task.checkCancellation()
            return nil
        }
    }

    private func probeBridge(session: String, home: String) async throws -> SSH? {
        let discover = ThunderboltRoute.discovery
        let local = try await Command("/bin/sh", ["-c", discover]).run().output()
        guard let bridge = ThunderboltRoute.Bridge(local) else { return nil }
        let config = try await Command("/usr/bin/ssh", ssh.options + ["-G", name]).run().output()
        guard let key = ThunderboltRoute.lookupName(config: config) else { return nil }

        let metadata = try await shell(#"printf '%s\0' "$(/usr/bin/id -un)""# + "\n" + discover)
            .components(separatedBy: "\0")
        guard metadata.count == 2, !metadata[0].isEmpty,
              let remote = ThunderboltRoute.Bridge(metadata[1]), bridge.reaches(remote) else { return nil }
        // Ask about the interface we bind to. An unscoped lookup may select
        // Wi-Fi when several interfaces have the same link-local subnet.
        let route = try await Command("/sbin/route", ["-n", "get", "-ifscope", bridge.device, remote.address]).run().output()
        guard route.split(separator: "\n").contains(where: {
            $0.split(whereSeparator: \.isWhitespace).map(String.init) == ["interface:", bridge.device]
        }) else { return nil }

        // A fresh control socket prevents reuse of a master authenticated to
        // another alias. Verify the return route and actual socket endpoints.
        let candidate = ThunderboltRoute(local: bridge.address, peer: remote.address, hostKey: key)
        var direct = ssh
        direct.thunderbolt = candidate
        let verify = #"""
        device=$(/sbin/route -n get -ifscope \#(remote.device) \#(bridge.address) | /usr/bin/awk '$1 == "interface:" { print $2 }')
        [ "$device" = "\#(remote.device)" ] || exit 1
        printf '%s\0%s\0%s\0%s' "$(/usr/sbin/sysctl -n kern.bootsessionuuid)" "$(/usr/bin/id -un)" "$PWD" "$SSH_CONNECTION"
        """#
        let answer = try await Command("/usr/bin/ssh", direct.options + [name, "sh -c \(shellQuote(verify))"]).run().output()
        return candidate.confirms(answer, session: session, account: metadata[0], home: home) ? direct : nil
    }
}
