import Foundation
#if canImport(UIKit)
import UIKit
#endif

public final class DeviceIdentity: @unchecked Sendable {
    private enum Key {
        static let deviceID = "lanft.deviceID"
        static let displayName = "lanft.displayName"
    }

    private let lock = NSLock()
    private let defaults: UserDefaults
    private var storedID: String
    private var storedName: String

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let existing = defaults.string(forKey: Key.deviceID), !existing.isEmpty {
            storedID = existing
        } else {
            storedID = UUID().uuidString.lowercased()
            defaults.set(storedID, forKey: Key.deviceID)
        }

        if let existing = defaults.string(forKey: Key.displayName), !existing.isEmpty {
            storedName = existing
        } else {
            storedName = Self.systemDeviceName()
            defaults.set(storedName, forKey: Key.displayName)
        }
    }

    public var id: String {
        lock.withLock { storedID }
    }

    public var name: String {
        lock.withLock { storedName }
    }

    public func updateName(_ newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.withLock {
            storedName = trimmed
            defaults.set(trimmed, forKey: Key.displayName)
        }
    }

    public func announcement() -> DeviceAnnouncement {
        DeviceAnnouncement(id: id, name: name, platform: "iOS")
    }

    private static func systemDeviceName() -> String {
        #if canImport(UIKit)
        let name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "iPhone" : name
        #else
        return Host.current().localizedName ?? "Apple Device"
        #endif
    }
}

extension NSLock {
    @discardableResult
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
