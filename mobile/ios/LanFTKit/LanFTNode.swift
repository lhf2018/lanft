import Foundation
import SwiftUI
import Darwin

@MainActor
public final class LanFTNode: ObservableObject {
    @Published public private(set) var peers: [Peer] = []
    @Published public private(set) var transfers: [TransferSnapshot] = []
    @Published public private(set) var pendingOffer: IncomingOffer?
    @Published public private(set) var running = false
    @Published public var errorMessage: String?
    @Published public private(set) var deviceName: String
    @Published public private(set) var localAddress = "—"

    public let identity: DeviceIdentity
    public let store: TransferStore
    private let discovery: DiscoveryService
    private let server: PeerHTTPServer
    private let client: PeerClient
    private var refreshTimer: Timer?

    public init() {
        let identity = DeviceIdentity()
        let store = TransferStore()
        self.identity = identity
        self.store = store
        self.discovery = DiscoveryService(identity: identity)
        self.server = PeerHTTPServer(identity: identity, transfers: store)
        self.client = PeerClient(identity: identity, transfers: store)
        self.deviceName = identity.name
    }

    public func start() {
        guard !running else { return }
        do {
            try discovery.start()
            try server.start { [weak self] error in
                Task { @MainActor in self?.errorMessage = "接收服务启动失败：\(error.localizedDescription)" }
            }
            running = true
            refresh()
            let node = self
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
                guard self != nil else { return }
                Task { @MainActor [weak node] in node?.refresh() }
            }
        } catch {
            errorMessage = "LanFT 启动失败：\(error.localizedDescription)"
            stop()
        }
    }

    public func stop() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        discovery.stop()
        server.stop()
        running = false
    }

    public func refresh() {
        peers = discovery.peers()
        transfers = store.transfers().sorted { $0.id > $1.id }
        pendingOffer = store.pendingOffers().first
        localAddress = Self.localIPv4() ?? "—"
    }

    public func updateName(_ name: String) {
        identity.updateName(name)
        deviceName = identity.name
    }

    public func addManual(host: String, portText: String) {
        let port = Int(portText) ?? Int(LanFTConstants.transferPort)
        Task {
            do {
                let peer = try await client.probe(host: host, port: port)
                discovery.upsertManual(peer)
                refresh()
            } catch {
                errorMessage = "连接不上对方，请检查防火墙或手动修改 IP：\(error.localizedDescription)"
            }
        }
    }

    public func acceptPending(saveTo directory: URL? = nil) {
        guard let offer = pendingOffer else { return }
        do {
            try store.accept(offerID: offer.id, saveDirectory: directory, securityScopedURL: directory)
            refresh()
        }
        catch { errorMessage = error.localizedDescription }
    }

    public func rejectPending() {
        guard let offer = pendingOffer else { return }
        do { try store.reject(offerID: offer.id); refresh() }
        catch { errorMessage = error.localizedDescription }
    }

    public func send(fileURL: URL, to peer: Peer) {
        send(fileURLs: [fileURL], to: peer)
    }

    public func send(text: String, to peer: Peer) {
        Task {
            do { try await client.send(text: text, to: peer) }
            catch { errorMessage = "发送失败：\(error.localizedDescription)" }
            refresh()
        }
    }

    public func send(fileURLs: [URL], to peer: Peer) {
        guard !fileURLs.isEmpty else { return }
        Task {
            do {
                for fileURL in fileURLs { try await client.send(fileURL: fileURL, to: peer) }
            }
            catch { errorMessage = "发送失败：\(error.localizedDescription)" }
            refresh()
        }
    }

    private static func localIPv4() -> String? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let first = addresses else { return nil }
        defer { freeifaddrs(addresses) }
        var fallback: String?
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            guard let address = interface.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: interface.ifa_name)
            guard name != "lo0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let length = socklen_t(address.pointee.sa_len)
            guard getnameinfo(address, length, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let value = String(cString: host)
            if name == "en0" || name == "en1" { return value }
            fallback = fallback ?? value
        }
        return fallback
    }
}