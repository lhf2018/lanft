import Foundation

public final class TransferStore: @unchecked Sendable {
    public struct ReceiveTarget: Sendable {
        public let offerID: String
        public let fileURL: URL
        public let expectedSize: Int64
    }

    private final class OfferRecord {
        let id: String
        let fromID: String
        let fromName: String
        let name: String
        let size: Int64
        let kind: String
        let preview: String
        let createdAt: Date
        var status: TransferStatus
        var token: String?
        var fileURL: URL?
        var text: String?
        var saveDirectory: URL?
        var securityScopedURL: URL?

        init(id: String, fromID: String, fromName: String, name: String, size: Int64, kind: String, preview: String) {
            self.id = id
            self.fromID = fromID
            self.fromName = fromName
            self.name = name
            self.size = size
            self.kind = kind
            self.preview = preview
            self.createdAt = Date()
            self.status = .pending
        }

        var snapshot: IncomingOffer {
            IncomingOffer(
                id: id,
                fromID: fromID,
                fromName: fromName,
                name: name,
                size: size,
                kind: kind,
                preview: preview,
                createdAt: createdAt,
                status: status
            )
        }
    }

    private let lock = NSLock()
    private var offers: [String: OfferRecord] = [:]
    private var tokenToOffer: [String: String] = [:]
    private var transferRecords: [String: TransferSnapshot] = [:]
    public let saveDirectory: URL

    public init(saveDirectory: URL? = nil) {
        if let saveDirectory {
            self.saveDirectory = saveDirectory
        } else {
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            self.saveDirectory = documents.appendingPathComponent("LanFT", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.saveDirectory, withIntermediateDirectories: true)
    }

    func createIncoming(_ request: OfferRequest) throws -> IncomingOffer {
        let name = try sanitizeFileName(request.name)
        guard request.size >= 0 else { throw LanFTError.server("文件大小无效") }
        let id = UUID().uuidString.lowercased()
        let kind = request.kind == "text" ? "text" : "file"
        if kind == "text", request.size > Int64(LanFTConstants.maxTextBytes) {
            throw LanFTError.server("文字不能超过 64 KiB")
        }
        let record = OfferRecord(
            id: id,
            fromID: request.fromId,
            fromName: request.fromName,
            name: name,
            size: request.size,
            kind: kind,
            preview: String((request.preview ?? "").prefix(160))
        )
        return lock.withLock {
            offers[id] = record
            return record.snapshot
        }
    }

    public func pendingOffers() -> [IncomingOffer] {
        lock.withLock {
            offers.values
                .filter { $0.status == .pending }
                .map(\.snapshot)
                .sorted { $0.createdAt < $1.createdAt }
        }
    }

    public func accept(offerID: String, saveDirectory: URL? = nil, securityScopedURL: URL? = nil) throws {
        try lock.withLock {
            guard let record = offers[offerID], record.status == .pending else {
                throw LanFTError.server("接收请求不存在或状态已改变")
            }
            guard Date().timeIntervalSince(record.createdAt) <= LanFTConstants.offerTTL else {
                record.status = .expired
                throw LanFTError.expired
            }
            if let directory = saveDirectory {
                record.saveDirectory = directory
            }
            if let scoped = securityScopedURL {
                record.securityScopedURL = scoped
            }
            let token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
                + UUID().uuidString.replacingOccurrences(of: "-", with: "")
            record.token = token
            record.status = .accepted
            tokenToOffer[token] = offerID
        }
    }

    public func reject(offerID: String) throws {
        try lock.withLock {
            guard let record = offers[offerID], record.status == .pending else {
                throw LanFTError.server("接收请求不存在或状态已改变")
            }
            record.status = .rejected
        }
    }

    func cancelIncoming(offerID: String) throws {
        try lock.withLock {
            guard let record = offers[offerID] else { throw LanFTError.server("接收请求不存在") }
            guard record.status == .pending || record.status == .accepted || record.status == .receiving else { return }
            record.status = .cancelled
            if let token = record.token { tokenToOffer.removeValue(forKey: token) }
            if let url = record.fileURL { try? FileManager.default.removeItem(at: url) }
            releaseScope(record)
            if var transfer = transferRecords[offerID] {
                transfer.status = .cancelled
                transfer.bytesPerSecond = 0
                transfer.error = "对方已停止传输"
                transferRecords[offerID] = transfer
            }
        }
    }

    func offerStatus(offerID: String) -> (TransferStatus, String?)? {
        lock.withLock {
            guard let record = offers[offerID] else { return nil }
            if record.status == .pending,
               Date().timeIntervalSince(record.createdAt) > LanFTConstants.offerTTL {
                record.status = .expired
            }
            return (record.status, record.token)
        }
    }

    func beginReceive(token: String, contentLength: Int64) throws -> ReceiveTarget {
        try lock.withLock {
            guard let offerID = tokenToOffer[token], let record = offers[offerID] else {
                throw LanFTError.server("无效 token")
            }
            guard record.status == .accepted || record.status == .receiving else {
                throw LanFTError.server("文件尚未被接受")
            }
            guard Date().timeIntervalSince(record.createdAt) <= LanFTConstants.offerTTL else {
                record.status = .expired
                throw LanFTError.expired
            }
            guard contentLength == record.size else {
                throw LanFTError.server("文件大小与请求不一致")
            }
            let directory = record.saveDirectory ?? saveDirectory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = uniqueFileURL(in: directory, name: record.name)
            guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
                throw LanFTError.server("无法创建接收文件")
            }
            record.fileURL = destination
            record.status = .receiving
            transferRecords[offerID] = TransferSnapshot(
                id: offerID,
                name: record.name,
                direction: "in",
                status: .receiving,
                total: record.size,
                completed: 0,
                bytesPerSecond: 0,
                error: nil,
                kind: record.kind,
                text: nil
            )
            return ReceiveTarget(offerID: offerID, fileURL: destination, expectedSize: record.size)
        }
    }

    func updateReceiveProgress(offerID: String, completed: Int64, bytesPerSecond: Int64) {
        lock.withLock {
            guard var transfer = transferRecords[offerID] else { return }
            transfer.completed = completed
            transfer.bytesPerSecond = bytesPerSecond
            transferRecords[offerID] = transfer
        }
    }

    func finishReceive(offerID: String, error: Error?) {
        lock.withLock {
            guard let record = offers[offerID] else { return }
            if let token = record.token { tokenToOffer.removeValue(forKey: token) }
            if record.status == .cancelled {
                if let url = record.fileURL { try? FileManager.default.removeItem(at: url) }
                releaseScope(record)
                if var transfer = transferRecords[offerID] {
                    transfer.status = .cancelled
                    transfer.bytesPerSecond = 0
                    transferRecords[offerID] = transfer
                }
                return
            }
            if let error {
                record.status = .failed
                if let url = record.fileURL { try? FileManager.default.removeItem(at: url) }
                releaseScope(record)
                if var transfer = transferRecords[offerID] {
                    transfer.status = .failed
                    transfer.error = error.localizedDescription
                    transferRecords[offerID] = transfer
                }
            } else {
                record.status = .done
                if record.kind == "text", record.size <= 128 * 1024, let url = record.fileURL {
                    record.text = try? String(contentsOf: url, encoding: .utf8)
                }
                releaseScope(record)
                if var transfer = transferRecords[offerID] {
                    transfer.status = .done
                    transfer.completed = transfer.total
                    transfer.bytesPerSecond = 0
                    transfer.text = record.text
                    transferRecords[offerID] = transfer
                }
            }
        }
    }

    public func trackOutbound(id: String, name: String, size: Int64, kind: String = "file", text: String? = nil) {
        lock.withLock {
            transferRecords[id] = TransferSnapshot(
                id: id,
                name: name,
                direction: "out",
                status: .pending,
                total: size,
                completed: 0,
                bytesPerSecond: 0,
                error: nil,
                kind: kind,
                text: text
            )
        }
    }

    public func updateOutbound(
        id: String,
        status: TransferStatus,
        completed: Int64? = nil,
        bytesPerSecond: Int64 = 0,
        error: String? = nil
    ) {
        lock.withLock {
            guard var transfer = transferRecords[id] else { return }
            transfer.status = status
            if let completed { transfer.completed = completed }
            transfer.bytesPerSecond = bytesPerSecond
            transfer.error = error
            transferRecords[id] = transfer
        }
    }

    public func transfers() -> [TransferSnapshot] {
        lock.withLock { Array(transferRecords.values) }
    }

    private func sanitizeFileName(_ rawName: String) throws -> String {
        let normalized = rawName.replacingOccurrences(of: "\\", with: "/")
        let name = URL(fileURLWithPath: normalized).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.contains("..") else {
            throw LanFTError.server("文件名无效")
        }
        return name
    }

    private func uniqueFileURL(in directory: URL, name: String) -> URL {
        let original = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: original.path) else { return original }
        let ext = original.pathExtension
        let base = original.deletingPathExtension().lastPathComponent
        for index in 1..<1_000 {
            let candidateName = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
            let candidate = directory.appendingPathComponent(candidateName)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return directory.appendingPathComponent("\(base)-\(UUID().uuidString.prefix(8)).\(ext)")
    }

    private func releaseScope(_ record: OfferRecord) {
        record.securityScopedURL?.stopAccessingSecurityScopedResource()
        record.securityScopedURL = nil
    }
}
