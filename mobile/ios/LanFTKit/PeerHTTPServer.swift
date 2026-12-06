import Foundation
import Network

public final class PeerHTTPServer: @unchecked Sendable {
    private let identity: DeviceIdentity
    private let transfers: TransferStore
    private let port: UInt16
    private let queue = DispatchQueue(label: "com.lanft.peer-server", qos: .utility)
    private var listener: NWListener?

    public init(identity: DeviceIdentity, transfers: TransferStore, port: UInt16 = LanFTConstants.transferPort) {
        self.identity = identity
        self.transfers = transfers
        self.port = port
    }

    public func start(onError: @escaping (Error) -> Void) throws {
        guard listener == nil else { return }
        guard let listenerPort = NWEndpoint.Port(rawValue: port) else {
            throw LanFTError.server("接收端口无效")
        }
        let listener = try NWListener(using: .tcp, on: listenerPort)
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        listener.stateUpdateHandler = { state in
            if case .failed(let error) = state { onError(error) }
        }
        self.listener = listener
        listener.start(queue: queue)
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ connection: NWConnection) {
        let request = RequestContext(connection: connection)
        // The handler keeps a strong reference to the request for the lifetime
        // of the connection. Capturing it weakly would let it deallocate right
        // after this method returns, so the connection would accept TCP but
        // never read the request or send a response.
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: self.receive(request)
            case .failed(let error): request.fail(error, store: self.transfers)
            case .cancelled: request.close(store: self.transfers)
            default: break
            }
        }
        connection.start(queue: queue)
    }

    private func receive(_ request: RequestContext) {
        request.connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self, weak request] data, _, complete, error in
            guard let self, let request else { return }
            if let data, !data.isEmpty {
                do { try self.consume(data, request: request) }
                catch {
                    request.abortReceive(error, store: self.transfers)
                    self.respond(request, status: 400, json: ["error": error.localizedDescription])
                }
            }
            if let error {
                request.fail(error, store: self.transfers)
                return
            }
            if complete {
                if request.isBlob, request.receivedBody != request.contentLength {
                    request.fail(LanFTError.server("文件大小不匹配"), store: self.transfers)
                } else if !request.finished {
                    request.connection.cancel()
                    request.finish()
                }
                return
            }
            if !request.finished { self.receive(request) }
        }
    }

    private func consume(_ data: Data, request: RequestContext) throws {
        if !request.headersParsed {
            request.buffer.append(data)
            guard let boundary = request.buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if request.buffer.count > 64 * 1024 { throw LanFTError.server("请求头过大") }
                return
            }
            let headerData = request.buffer[..<boundary.lowerBound]
            let bodyStart = boundary.upperBound
            let initialBody = Data(request.buffer[bodyStart...])
            request.buffer.removeAll(keepingCapacity: false)
            try parseHeaders(Data(headerData), request: request)
            if request.isBlob {
                try prepareBlob(request)
                if !initialBody.isEmpty { try writeBlob(initialBody, request: request) }
            } else {
                request.buffer.append(initialBody)
                try finishJSONRequestIfReady(request)
            }
            return
        }

        if request.isBlob {
            try writeBlob(data, request: request)
        } else {
            request.buffer.append(data)
            try finishJSONRequestIfReady(request)
        }
    }

    private func parseHeaders(_ data: Data, request: RequestContext) throws {
        guard let text = String(data: data, encoding: .utf8) else { throw LanFTError.invalidResponse }
        let lines = text.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ") ?? []
        guard first.count >= 2 else { throw LanFTError.invalidResponse }
        request.method = String(first[0]).uppercased()
        request.path = String(first[1]).removingPercentEncoding ?? String(first[1])
        for line in lines.dropFirst() {
            guard let separator = line.firstIndex(of: ":") else { continue }
            let key = line[..<separator].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            request.headers[key] = value
        }
        request.contentLength = Int64(request.headers["content-length"] ?? "0") ?? 0
        request.headersParsed = true
        request.isBlob = request.method == "PUT" && request.path == "/v1/blob"
    }

    private func finishJSONRequestIfReady(_ request: RequestContext) throws {
        guard Int64(request.buffer.count) >= request.contentLength else { return }
        switch (request.method, request.path) {
        case ("GET", "/v1/health"):
            respond(request, json: ["ok": true])
        case ("GET", "/v1/device"):
            respond(request, encodable: DeviceResponse(id: identity.id, name: identity.name, platform: "iOS", ver: LanFTConstants.protocolVersion))
        case ("POST", "/v1/offer"):
            let offer = try JSONDecoder().decode(OfferRequest.self, from: Data(request.buffer.prefix(Int(request.contentLength))))
            let incoming = try transfers.createIncoming(offer)
            respond(request, encodable: OfferResponse(ok: true, offerId: incoming.id))
        case ("GET", let path) where path.hasPrefix("/v1/offer/"):
            let id = String(path.dropFirst("/v1/offer/".count))
            guard let (status, token) = transfers.offerStatus(offerID: id) else {
                respond(request, status: 404, json: ["error": "not found"])
                return
            }
            respond(request, encodable: OfferStatusResponse(status: status.rawValue, token: (status == .accepted || status == .receiving) ? token : nil))
        case ("POST", let path) where path.hasPrefix("/v1/offer/") && path.hasSuffix("/cancel"):
            let id = String(path.dropFirst("/v1/offer/".count).dropLast("/cancel".count))
            try transfers.cancelIncoming(offerID: id)
            respond(request, json: ["ok": true])
        default:
            respond(request, status: 404, json: ["error": "not found"])
        }
    }

    private func prepareBlob(_ request: RequestContext) throws {
        guard request.method == "PUT" else { throw LanFTError.server("请求方法无效") }
        let auth = request.headers["authorization"] ?? ""
        guard auth.lowercased().hasPrefix("bearer ") else { throw LanFTError.server("需要 token") }
        let token = String(auth.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        let target = try transfers.beginReceive(token: token, contentLength: request.contentLength)
        request.receiveTarget = target
        request.fileHandle = try FileHandle(forWritingTo: target.fileURL)
        request.startedAt = Date()
        request.lastProgressAt = Date()
    }

    private func writeBlob(_ data: Data, request: RequestContext) throws {
        guard let target = request.receiveTarget, let file = request.fileHandle else { throw LanFTError.server("接收未初始化") }
        let remaining = target.expectedSize - request.receivedBody
        guard remaining >= Int64(data.count) else { throw LanFTError.server("收到的数据超过声明大小") }
        try file.write(contentsOf: data)
        request.receivedBody += Int64(data.count)
        request.windowBytes += Int64(data.count)
        let now = Date()
        if now.timeIntervalSince(request.lastProgressAt) >= 0.2 {
            let elapsed = max(0.001, now.timeIntervalSince(request.lastProgressAt))
            transfers.updateReceiveProgress(offerID: target.offerID, completed: request.receivedBody, bytesPerSecond: Int64(Double(request.windowBytes) / elapsed))
            request.windowBytes = 0
            request.lastProgressAt = now
        }
        if request.receivedBody == target.expectedSize {
            try file.close()
            request.fileHandle = nil
            transfers.updateReceiveProgress(offerID: target.offerID, completed: target.expectedSize, bytesPerSecond: 0)
            transfers.finishReceive(offerID: target.offerID, error: nil)
            respond(request, json: ["ok": true])
        }
    }

    private func respond<T: Encodable>(_ request: RequestContext, status: Int = 200, encodable: T) {
        guard let body = try? JSONEncoder().encode(encodable) else { return }
        send(request, status: status, body: body)
    }

    private func respond(_ request: RequestContext, status: Int = 200, json: [String: Any]) {
        let body = (try? JSONSerialization.data(withJSONObject: json)) ?? Data("{}".utf8)
        send(request, status: status, body: body)
    }

    private func send(_ request: RequestContext, status: Int, body: Data) {
        guard !request.finished else { return }
        request.finished = true
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found"][status] ?? "Error"
        let header = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        request.connection.send(content: response, completion: .contentProcessed { _ in
            request.connection.cancel()
            request.finish()
        })
    }
}

private final class RequestContext: @unchecked Sendable {
    let connection: NWConnection
    var buffer = Data()
    var headers: [String: String] = [:]
    var method = ""
    var path = ""
    var contentLength: Int64 = 0
    var receivedBody: Int64 = 0
    var headersParsed = false
    var isBlob = false
    var finished = false
    var receiveTarget: TransferStore.ReceiveTarget?
    var fileHandle: FileHandle?
    var startedAt = Date()
    var lastProgressAt = Date()
    var windowBytes: Int64 = 0

    init(connection: NWConnection) { self.connection = connection }

    func fail(_ error: Error, store: TransferStore) {
        abortReceive(error, store: store)
        finished = true
        connection.cancel()
        finish()
    }

    func abortReceive(_ error: Error, store: TransferStore) {
        if let target = receiveTarget { store.finishReceive(offerID: target.offerID, error: error) }
        try? fileHandle?.close()
        fileHandle = nil
        receiveTarget = nil
    }

    func close(store: TransferStore) {
        if !finished, let target = receiveTarget, receivedBody != target.expectedSize {
            store.finishReceive(offerID: target.offerID, error: LanFTError.server("连接中断"))
        }
        finish()
    }

    /// Breaks the connection <-> request retain cycle and releases the file.
    func finish() {
        connection.stateUpdateHandler = nil
        try? fileHandle?.close()
        fileHandle = nil
        receiveTarget = nil
    }
}
