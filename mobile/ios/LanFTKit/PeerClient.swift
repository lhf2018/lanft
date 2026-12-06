import Foundation

public final class PeerClient: NSObject, @unchecked Sendable {
    private let identity: DeviceIdentity
    private let transfers: TransferStore
    private let delegate: UploadDelegate
    private lazy var uploadSession = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
    private let requestSession: URLSession

    public init(identity: DeviceIdentity, transfers: TransferStore) {
        self.identity = identity
        self.transfers = transfers
        self.delegate = UploadDelegate(transfers: transfers)
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 5
        self.requestSession = URLSession(configuration: configuration)
        super.init()
    }

    public func probe(host: String, port: Int = Int(LanFTConstants.transferPort)) async throws -> Peer {
        let base = try makeBaseURL(host: host, port: port)
        let (data, response) = try await requestSession.data(from: base.appendingPathComponent("v1/device"))
        try validate(response)
        let device = try JSONDecoder().decode(DeviceResponse.self, from: data)
        return Peer(id: device.id, name: device.name, host: host, port: port, platform: device.platform, manual: true)
    }

    public func send(fileURL: URL, to peer: Peer) async throws {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }

        let values = try fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .nameKey])
        guard values.isRegularFile == true, let sizeValue = values.fileSize else { throw LanFTError.fileUnavailable }
        let name = values.name ?? fileURL.lastPathComponent
        try await sendFile(fileURL: fileURL, name: name, size: Int64(sizeValue), kind: "file", text: nil, to: peer)
    }

    /// Sends a text message as a small UTF-8 .txt so that peers that predate
    /// text messages still receive readable content.
    public func send(text: String, to peer: Peer) async throws {
        let data = Data(text.utf8)
        guard !data.isEmpty else { throw LanFTError.server("文字不能为空") }
        guard data.count <= LanFTConstants.maxTextBytes else {
            throw LanFTError.server("文字不能超过 64 KiB")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LanFT-Text", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = "文字消息 \(Self.textTimestamp()).txt"
        let fileURL = directory.appendingPathComponent(name)
        try data.write(to: fileURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: fileURL) }
        try await sendFile(fileURL: fileURL, name: name, size: Int64(data.count), kind: "text", text: text, to: peer)
    }

    private func sendFile(fileURL: URL, name: String, size: Int64, kind: String, text: String?, to peer: Peer) async throws {
        let localID = UUID().uuidString.lowercased()
        transfers.trackOutbound(id: localID, name: name, size: size, kind: kind, text: text)

        do {
            let base = try makeBaseURL(host: peer.host, port: peer.port)
            var offerRequest = URLRequest(url: base.appendingPathComponent("v1/offer"))
            offerRequest.httpMethod = "POST"
            offerRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var request = OfferRequest(
                offerId: localID,
                fromId: identity.id,
                fromName: identity.name,
                name: name,
                size: size,
                platform: "iOS",
                port: Int(LanFTConstants.transferPort)
            )
            request.kind = kind
            request.preview = text.map { Self.preview($0) }
            offerRequest.httpBody = try JSONEncoder().encode(request)
            let (offerData, offerHTTP) = try await requestSession.data(for: offerRequest)
            try validate(offerHTTP)
            let offer = try JSONDecoder().decode(OfferResponse.self, from: offerData)
            let token = try await waitForAcceptance(base: base, offerID: offer.offerId, localID: localID)

            transfers.updateOutbound(id: localID, status: .sending)
            var upload = URLRequest(url: base.appendingPathComponent("v1/blob"))
            upload.httpMethod = "PUT"
            upload.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            upload.setValue(String(size), forHTTPHeaderField: "Content-Length")
            let response = try await delegate.upload(session: uploadSession, request: upload, fileURL: fileURL, transferID: localID)
            try validate(response)
            transfers.updateOutbound(id: localID, status: .done, completed: size)
        } catch {
            transfers.updateOutbound(id: localID, status: .failed, error: error.localizedDescription)
            throw error
        }
    }

    private static func textTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return formatter.string(from: Date())
    }

    private static func preview(_ text: String) -> String {
        let flat = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if flat.count > 140 {
            return String(flat.prefix(140)) + "…"
        }
        return flat
    }

    private func waitForAcceptance(base: URL, offerID: String, localID: String) async throws -> String {
        let deadline = Date().addingTimeInterval(LanFTConstants.offerTTL)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 400_000_000)
            let (data, response) = try await requestSession.data(from: base.appendingPathComponent("v1/offer/\(offerID)"))
            try validate(response)
            let status = try JSONDecoder().decode(OfferStatusResponse.self, from: data)
            switch TransferStatus(rawValue: status.status) {
            case .accepted, .receiving:
                guard let token = status.token, !token.isEmpty else { throw LanFTError.invalidResponse }
                return token
            case .rejected: throw LanFTError.rejected
            case .expired: throw LanFTError.expired
            case .cancelled: throw LanFTError.cancelled
            case .failed: throw LanFTError.server("对方接收失败")
            default: transfers.updateOutbound(id: localID, status: .pending)
            }
        }
        throw LanFTError.timedOut
    }

    private func makeBaseURL(host: String, port: Int) throws -> URL {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, (1...65_535).contains(port) else { throw LanFTError.invalidAddress }
        var components = URLComponents()
        components.scheme = "http"
        components.host = trimmed
        components.port = port
        guard let url = components.url else { throw LanFTError.invalidAddress }
        return url
    }

    private func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw LanFTError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw LanFTError.server("对方返回错误（\(http.statusCode)）") }
    }
}

private final class UploadDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let transfers: TransferStore
    private let lock = NSLock()
    private var transferIDs: [Int: String] = [:]
    private var continuations: [Int: CheckedContinuation<URLResponse, Error>] = [:]
    private var lastSamples: [Int: (Date, Int64)] = [:]

    init(transfers: TransferStore) { self.transfers = transfers }

    func upload(session: URLSession, request: URLRequest, fileURL: URL, transferID: String) async throws -> URLResponse {
        try await withCheckedThrowingContinuation { continuation in
            let task = session.uploadTask(with: request, fromFile: fileURL)
            lock.withLock {
                transferIDs[task.taskIdentifier] = transferID
                continuations[task.taskIdentifier] = continuation
                lastSamples[task.taskIdentifier] = (Date(), 0)
            }
            task.resume()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        let sample = lock.withLock { () -> (String?, Int64) in
            guard let id = transferIDs[task.taskIdentifier] else { return (nil, 0) }
            let previous = lastSamples[task.taskIdentifier] ?? (Date(), 0)
            let now = Date()
            let elapsed = max(0.001, now.timeIntervalSince(previous.0))
            let bps = Int64(Double(totalBytesSent - previous.1) / elapsed)
            lastSamples[task.taskIdentifier] = (now, totalBytesSent)
            return (id, bps)
        }
        if let id = sample.0 { transfers.updateOutbound(id: id, status: .sending, completed: totalBytesSent, bytesPerSecond: sample.1) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let continuation = lock.withLock { () -> CheckedContinuation<URLResponse, Error>? in
            transferIDs.removeValue(forKey: task.taskIdentifier)
            lastSamples.removeValue(forKey: task.taskIdentifier)
            return continuations.removeValue(forKey: task.taskIdentifier)
        }
        guard let continuation else { return }
        if let error { continuation.resume(throwing: error) }
        else if let response = task.response { continuation.resume(returning: response) }
        else { continuation.resume(throwing: LanFTError.invalidResponse) }
    }
}
