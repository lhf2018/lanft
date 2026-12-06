import XCTest
@testable import LanFT

final class LanFTKitTests: XCTestCase {
    func testAnnouncementRoundTrip() throws {
        let original = DeviceAnnouncement(id: "device-1", name: "测试 iPhone", platform: "iOS")
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(DeviceAnnouncement.self, from: data)
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.magic, "LANFT1")
    }

    func testOfferAcceptAndReceive() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TransferStore(saveDirectory: directory)
        let offer = try store.createIncoming(OfferRequest(offerId: nil, fromId: "sender", fromName: "Sender", name: "hello.txt", size: 5))
        try store.accept(offerID: offer.id)
        let status = try XCTUnwrap(store.offerStatus(offerID: offer.id))
        XCTAssertEqual(status.0, .accepted)
        let target = try store.beginReceive(token: try XCTUnwrap(status.1), contentLength: 5)
        XCTAssertEqual(target.expectedSize, 5)
        store.finishReceive(offerID: offer.id, error: nil)
        XCTAssertEqual(store.offerStatus(offerID: offer.id)?.0, .done)
    }

    func testSanitizesPathTraversalName() throws {
        let store = TransferStore(saveDirectory: FileManager.default.temporaryDirectory)
        let offer = try store.createIncoming(OfferRequest(offerId: nil, fromId: "sender", fromName: "Sender", name: "../secret.txt", size: 1))
        XCTAssertEqual(offer.name, "secret.txt")
        XCTAssertThrowsError(try store.createIncoming(OfferRequest(offerId: nil, fromId: "sender", fromName: "Sender", name: "bad..name", size: 1)))
    }

    func testCancelledReceiveCannotBecomeDone() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TransferStore(saveDirectory: directory)
        let offer = try store.createIncoming(OfferRequest(offerId: nil, fromId: "sender", fromName: "Sender", name: "large.bin", size: 4))
        try store.accept(offerID: offer.id)
        let token = try XCTUnwrap(store.offerStatus(offerID: offer.id)?.1)
        _ = try store.beginReceive(token: token, contentLength: 4)

        try store.cancelIncoming(offerID: offer.id)
        store.finishReceive(offerID: offer.id, error: nil)

        XCTAssertEqual(store.offerStatus(offerID: offer.id)?.0, .cancelled)
        XCTAssertEqual(store.transfers().first(where: { $0.id == offer.id })?.status, .cancelled)
    }

    func testRejectsOversizedTextOffer() throws {
        let store = TransferStore(saveDirectory: FileManager.default.temporaryDirectory)
        XCTAssertThrowsError(
            try store.createIncoming(
                OfferRequest(
                    offerId: nil,
                    fromId: "sender",
                    fromName: "Sender",
                    name: "message.txt",
                    size: Int64(LanFTConstants.maxTextBytes + 1),
                    kind: "text"
                )
            )
        )
    }

    func testTextOfferIncludesSenderEndpoint() throws {
        let request = OfferRequest(
            offerId: "offer",
            fromId: "ios",
            fromName: "iPhone",
            name: "message.txt",
            size: 5,
            kind: "text",
            preview: "hello",
            platform: "iOS",
            port: Int(LanFTConstants.transferPort)
        )
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        XCTAssertEqual(object["platform"] as? String, "iOS")
        XCTAssertEqual(object["port"] as? Int, Int(LanFTConstants.transferPort))
    }
}
