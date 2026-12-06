#if canImport(Darwin)
import Darwin
#elseif canImport(Android)
import Android
#endif
import Foundation
#if canImport(os)
import os
#endif

/// Waking a recorder that has left the network.
///
/// A recorder in network standby answers its API, and `X_PowerControl` is the way to bring it out of that.
/// This is for the state below that: the box has dropped off the LAN entirely and answers nothing, which a
/// BDZ-FBT4100 does on its own after a while. Only a magic packet gets it back, and the recorder tells us
/// it supports one: `X_WakeupOnLAN` is `1` in its `description.xml`.
///
/// The addresses to send to come from the recorder itself (`X_GetPrivateIp` gives `macAddress` and
/// `wirelessMacAddress`, and a packet goes to both: `SessionState.macsToWake`), so nobody has to type them in —
/// iOS cannot read the ARP table, which is the only other place they could come from.
public enum WakeOnLan {
    /// Accepts the shapes a recorder or a person writes a MAC in: colons, hyphens, or nothing at all, in
    /// either case. Returns the lower-case colon form, or nil if it is not six bytes.
    public static func normalise(_ mac: String) -> String? {
        let digits = mac.lowercased().filter { $0.isHexDigit }
        guard digits.count == 12 else { return nil }
        return stride(from: 0, to: 12, by: 2)
            .map { String(digits[digits.index(digits.startIndex, offsetBy: $0)...].prefix(2)) }
            .joined(separator: ":")
    }

    /// Six 0xFF bytes, then the MAC sixteen times over: 102 bytes.
    public static func magicPacket(for mac: String) -> Data? {
        guard let normalised = normalise(mac) else { return nil }
        let bytes = normalised.split(separator: ":").compactMap { UInt8($0, radix: 16) }
        guard bytes.count == 6 else { return nil }
        return Data(repeating: 0xFF, count: 6) + Data(bytes).repeated(16)
    }

    /// Where to send a packet meant for a recorder at `host`: only to the recorder's own network, so that its MAC
    /// is not shouted across somebody else's Wi-Fi.
    ///
    /// - When one of `interfaces` is on the recorder's subnet (by that interface's own mask), the broadcast
    ///   address of each such subnet, which is what wakes it from the same network, then 255.255.255.255 and the
    ///   recorder's own address. Interfaces on any other network add nothing.
    /// - When none is (another Wi-Fi, cellular alone, a VPN tunnel, no network), the broadcast address of the
    ///   recorder's subnet, its mask guessed as /24 because nothing here says what it is, and the recorder's own
    ///   address. That is the only chance from the other side of a VPN, where nothing routes 255.255.255.255,
    ///   and it names nothing of this device's own networks.
    /// - When `host` is not an IPv4 address (a name, an IPv6 address) it cannot be placed, and the packet goes to
    ///   every interface's broadcast address, 255.255.255.255 and the name, as before: a rule that cannot tell
    ///   must not be the one that stops a recorder reached by name from ever being woken.
    ///
    /// Sending straight to the recorder's address needs something to know which machine that address belongs
    /// to: this device's ARP cache on the same network, the gateway's from the far side of a VPN. Whether a
    /// recorder that has left the network still answers ARP has not been measured. If it does not, the unicast
    /// goes nowhere once the entry has expired, and only a broadcast from inside the LAN can wake it.
    public static func addresses(forRecorderAt host: String,
                                 on interfaces: [LocalNetwork.Interface] = LocalNetwork.lanInterfaces()) -> [String] {
        let candidates: [String?]
        if let onIt = LocalNetwork.interfaces(interfaces, onTheSubnetOf: host) {
            if onIt.isEmpty {
                candidates = [LocalNetwork.broadcast(forHost: host), host]
            } else {
                candidates = onIt.map { LocalNetwork.broadcast(of: $0) } + ["255.255.255.255", host]
            }
        } else {
            candidates = LocalNetwork.broadcastAddresses(of: interfaces) + [host]
        }
        var out: [String] = []
        for candidate in candidates.compactMap({ $0 }) where !out.contains(candidate) {
            out.append(candidate)
        }
        return out
    }

    /// Sends the packet to every address on every port a recorder might be listening on. Returns how many sends
    /// the system accepted: anything above zero means the packet went out, which is as much as the sender can
    /// ever know, since nothing answers a magic packet. With local network access refused it is zero.
    ///
    /// A plain BSD socket with `SO_BROADCAST`, not the Network framework, which has no way to broadcast. What
    /// each destination did is logged at debug level (subsystem `RecorderKit`, category `wake`); see
    /// `LocalNetwork.broadcastAddresses` for which of them an iPhone is expected to let out.
    @discardableResult
    public static func wake(_ mac: String, addresses: [String],
                            ports: [UInt16] = [9, 7]) -> Int {
        guard let packet = magicPacket(for: mac) else { return 0 }
        var sent = 0
        for address in addresses {
            for port in ports where send(packet, to: address, port: port) {
                sent += 1
            }
        }
        return sent
    }

    /// How often to send the packet again while waiting for the recorder to answer it. Nothing acknowledges a
    /// magic packet and nothing sends a lost one again, so a single packet lost would leave the recorder asleep
    /// for the whole wait. Every five seconds is half a dozen packets in the half minute the app waits.
    public static let resendInterval: TimeInterval = 5

    private static let log = Logger(subsystem: "RecorderKit", category: "wake")

    private static func send(_ packet: Data, to address: String, port: UInt16) -> Bool {
        let handle = socket(AF_INET, SOCK_DGRAM, 0)
        guard handle >= 0 else {
            failed("socket", address, port)
            return false
        }
        defer { close(handle) }

        var on: Int32 = 1
        guard setsockopt(handle, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            failed("setsockopt", address, port)
            return false
        }

        var destination = sockaddr_in()
        #if canImport(Darwin)
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_port = port.bigEndian
        guard inet_pton(AF_INET, address, &destination.sin_addr) == 1 else {
            log.debug("magic packet: \(address, privacy: .public) is not an IPv4 address")
            return false
        }

        let count = withUnsafePointer(to: &destination) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddress in
                packet.withUnsafeBytes { bytes in
                    // A packet always has bytes; Android's `sendto` will not take the pointer to none.
                    bytes.baseAddress.map {
                        sendto(handle, $0, bytes.count, 0, sockaddress, socklen_t(MemoryLayout<sockaddr_in>.size))
                    } ?? -1
                }
            }
        }
        guard count == packet.count else {
            failed("sendto", address, port)
            return false
        }
        log.debug("magic packet: sent to \(address, privacy: .public):\(port, privacy: .public)")
        return true
    }

    /// Logs the errno the last call left, with where the packet was going. Read at once, before anything
    /// else can overwrite it.
    private static func failed(_ call: String, _ address: String, _ port: UInt16) {
        let code = errno
        let reason = String(cString: strerror(code))
        log.debug("""
            magic packet: \(call, privacy: .public) to \(address, privacy: .public):\(port, privacy: .public) \
            failed, errno \(code, privacy: .public) (\(reason, privacy: .public))
            """)
    }
}

private extension Array {
    func compacted<Wrapped>() -> [Wrapped] where Element == Wrapped? { compactMap { $0 } }
}

private extension Data {
    func repeated(_ times: Int) -> Data {
        var out = Data(capacity: count * times)
        for _ in 0..<times { out.append(self) }
        return out
    }
}
