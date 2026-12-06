import Darwin
import Foundation

public final class DiscoveryService: @unchecked Sendable {
    private let identity: DeviceIdentity
    private let stateLock = NSLock()
    private let queue = DispatchQueue(label: "com.lanft.discovery", qos: .utility)
    private var socketFD: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var timer: DispatchSourceTimer?
    private var peerRecords: [String: Peer] = [:]
    /// Last unicast reply per host, used to avoid a reply ping-pong.
    private var lastReply: [String: Date] = [:]

    public init(identity: DeviceIdentity) {
        self.identity = identity
    }

    public func start() throws {
        guard stateLock.withLock({ socketFD < 0 }) else { return }

        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw POSIXError(.EIO) }

        var enabled: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &enabled, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &enabled, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &enabled, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(LanFTConstants.discoveryPort).bigEndian
        address.sin_addr = in_addr(s_addr: INADDR_ANY)

        let bindResult = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            Darwin.close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        stateLock.withLock { socketFD = fd }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.readAvailablePackets(fd: fd) }
        source.setCancelHandler { Darwin.close(fd) }
        readSource = source
        source.resume()

        let announceTimer = DispatchSource.makeTimerSource(queue: queue)
        announceTimer.schedule(deadline: .now(), repeating: LanFTConstants.announceInterval)
        announceTimer.setEventHandler { [weak self] in self?.broadcast(fd: fd) }
        timer = announceTimer
        announceTimer.resume()
    }

    public func stop() {
        timer?.cancel()
        timer = nil
        readSource?.cancel()
        readSource = nil
        stateLock.withLock { socketFD = -1 }
    }

    public func peers() -> [Peer] {
        stateLock.withLock {
            let now = Date()
            peerRecords = peerRecords.filter { _, peer in
                peer.manual || now.timeIntervalSince(peer.lastSeen) <= LanFTConstants.peerTTL
            }
            return peerRecords.values.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }
    }

    public func upsertManual(_ peer: Peer) {
        stateLock.withLock {
            var value = peer
            value.manual = true
            value.lastSeen = Date()
            peerRecords[value.id] = value
        }
    }

    private func broadcast(fd: Int32) {
        guard let data = try? JSONEncoder().encode(identity.announcement()) else { return }
        for destination in broadcastDestinations() {
            send(data, fd: fd, to: destination)
        }
    }

    /// Every IPv4 subnet broadcast plus the limited broadcast address. Some
    /// access points forward only one of the two forms, and iOS may send a
    /// limited broadcast through the wrong interface, so cover all of them.
    private func broadcastDestinations() -> [in_addr] {
        var destinations: [in_addr] = [in_addr(s_addr: UInt32.max)]
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let first = addresses else { return destinations }
        defer { freeifaddrs(addresses) }

        var seen = Set<UInt32>()
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            guard let address = interface.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET),
                  let mask = interface.ifa_netmask else { continue }
            let name = String(cString: interface.ifa_name)
            guard name != "lo0" else { continue }

            let addressValue = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                $0.pointee.sin_addr.s_addr
            }
            let maskValue = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                $0.pointee.sin_addr.s_addr
            }
            let ip = UInt32(bigEndian: addressValue)
            let netmask = UInt32(bigEndian: maskValue)
            guard ip != 0, netmask != 0 else { continue }
            // Skip 169.254/16 link-local addresses.
            guard ip & 0xFFFF_0000 != 0xA9FE_0000 else { continue }

            let subnetBroadcast = ip | ~netmask
            guard seen.insert(subnetBroadcast).inserted else { continue }
            destinations.append(in_addr(s_addr: subnetBroadcast.bigEndian))
        }
        return destinations
    }

    private func send(_ data: Data, fd: Int32, to destination: in_addr) {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(LanFTConstants.discoveryPort).bigEndian
        address.sin_addr = destination

        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    _ = Darwin.sendto(
                        fd,
                        base,
                        data.count,
                        0,
                        $0,
                        socklen_t(MemoryLayout<sockaddr_in>.size)
                    )
                }
            }
        }
    }

    /// Answers the sender directly. A unicast reply always takes the route back
    /// to the device that announced itself, even when its broadcasts are
    /// filtered by the access point or leave through another interface.
    private func replyUnicast(fd: Int32, to host: String) {
        let now = Date()
        if let last = lastReply[host], now.timeIntervalSince(last) < 2 { return }
        lastReply[host] = now
        guard let data = try? JSONEncoder().encode(identity.announcement()) else { return }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(LanFTConstants.discoveryPort).bigEndian
        guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else { return }

        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    _ = Darwin.sendto(
                        fd,
                        base,
                        data.count,
                        0,
                        $0,
                        socklen_t(MemoryLayout<sockaddr_in>.size)
                    )
                }
            }
        }
    }

    private func readAvailablePackets(fd: Int32) {
        while true {
            var buffer = [UInt8](repeating: 0, count: 4_096)
            var sender = sockaddr_in()
            var senderLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &sender) { senderPointer in
                senderPointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                    Darwin.recvfrom(fd, &buffer, buffer.count, 0, socketAddress, &senderLength)
                }
            }
            if count < 0 {
                if errno == EWOULDBLOCK || errno == EAGAIN { return }
                return
            }
            guard count > 0 else { return }

            let payload = Data(buffer.prefix(count))
            guard let announcement = try? JSONDecoder().decode(DeviceAnnouncement.self, from: payload),
                  announcement.magic == LanFTConstants.magic,
                  announcement.ver == LanFTConstants.protocolVersion,
                  announcement.id != identity.id,
                  let host = ipv4String(sender.sin_addr) else { continue }

            let peer = Peer(
                id: announcement.id,
                name: announcement.name,
                host: host,
                port: announcement.port,
                platform: announcement.platform,
                lastSeen: Date(),
                manual: false
            )
            stateLock.withLock {
                if var existing = peerRecords[peer.id] {
                    existing.name = peer.name
                    existing.host = peer.host
                    existing.port = peer.port
                    existing.platform = peer.platform
                    existing.lastSeen = peer.lastSeen
                    peerRecords[peer.id] = existing
                } else {
                    peerRecords[peer.id] = peer
                }
            }
            replyUnicast(fd: fd, to: host)
        }
    }

    private func ipv4String(_ address: in_addr) -> String? {
        var address = address
        var output = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &address, &output, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
        return String(cString: output)
    }
}