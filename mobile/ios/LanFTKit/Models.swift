import Foundation

public enum LanFTConstants {
    public static let magic = "LANFT1"
    public static let protocolVersion = 1
    public static let transferPort: UInt16 = 53_317
    public static let discoveryPort: UInt16 = 53_319
    public static let announceInterval: TimeInterval = 3
    public static let peerTTL: TimeInterval = 15
    public static let offerTTL: TimeInterval = 5 * 60
    public static let maxTextBytes = 64 * 1024
}

public struct DeviceAnnouncement: Codable, Equatable, Sendable {
    public let magic: String
    public let ver: Int
    public let id: String
    public let name: String
    public let port: Int
    public let platform: String

    public init(id: String, name: String, port: Int = Int(LanFTConstants.transferPort), platform: String) {
        self.magic = LanFTConstants.magic
        self.ver = LanFTConstants.protocolVersion
        self.id = id
        self.name = name
        self.port = port
        self.platform = platform
    }
}

public struct Peer: Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var host: String
    public var port: Int
    public var platform: String
    public var lastSeen: Date
    public var manual: Bool

    public init(
        id: String,
        name: String,
        host: String,
        port: Int,
        platform: String,
        lastSeen: Date = Date(),
        manual: Bool = false
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.platform = platform
        self.lastSeen = lastSeen
        self.manual = manual
    }
}

public enum TransferStatus: String, Codable, Sendable {
    case pending
    case accepted
    case rejected
    case expired
    case sending
    case receiving
    case done
    case failed
    case cancelled
}

public struct IncomingOffer: Identifiable, Equatable, Sendable {
    public let id: String
    public let fromID: String
    public let fromName: String
    public let name: String
    public let size: Int64
    public let kind: String
    public let preview: String
    public let createdAt: Date
    public var status: TransferStatus
}

public struct TransferSnapshot: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let direction: String
    public var status: TransferStatus
    public let total: Int64
    public var completed: Int64
    public var bytesPerSecond: Int64
    public var error: String?
    public let kind: String
    public var text: String?

    public var fractionCompleted: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(completed) / Double(total)))
    }
}

struct OfferRequest: Codable {
    let offerId: String?
    let fromId: String
    let fromName: String
    let name: String
    let size: Int64
    var kind: String?
    var preview: String?
    var platform: String?
    var port: Int?

    init(
        offerId: String?,
        fromId: String,
        fromName: String,
        name: String,
        size: Int64,
        kind: String? = nil,
        preview: String? = nil,
        platform: String? = nil,
        port: Int? = nil
    ) {
        self.offerId = offerId
        self.fromId = fromId
        self.fromName = fromName
        self.name = name
        self.size = size
        self.kind = kind
        self.preview = preview
        self.platform = platform
        self.port = port
    }
}

struct OfferResponse: Codable {
    let ok: Bool
    let offerId: String
}

struct OfferStatusResponse: Codable {
    let status: String
    let token: String?
}

struct DeviceResponse: Codable {
    let id: String
    let name: String
    let platform: String
    let ver: Int
}

enum LanFTError: LocalizedError {
    case invalidAddress
    case invalidResponse
    case rejected
    case expired
    case timedOut
    case cancelled
    case fileUnavailable
    case server(String)

    var errorDescription: String? {
        switch self {
        case .invalidAddress: return "设备地址无效"
        case .invalidResponse: return "对方返回了无法识别的响应"
        case .rejected: return "对方拒绝了文件"
        case .expired: return "发送请求已过期"
        case .timedOut: return "等待对方确认超时"
        case .cancelled: return "传输已停止"
        case .fileUnavailable: return "无法读取所选文件"
        case .server(let message): return message
        }
    }
}
