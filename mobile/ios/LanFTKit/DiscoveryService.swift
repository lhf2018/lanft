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
        var destination = sockaddr_in()
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_port = in_port_t(LanFTConstants.discoveryPort).bigEndian
        inet_pton(AF_INET, "255.255.255.255", &destination.sin_addr)

        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            withUnsafePointer(to: &destination) {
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
        }
    }

    private func ipv4String(_ address: in_addr) -> String? {
        var address = address
        var output = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &address, &output, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
        return String(cString: output)
    }
}
