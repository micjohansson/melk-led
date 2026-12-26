import Foundation

public struct SettingsAdjustment: Decodable, Sendable {
    public let field: String
    public let steps: Int
}

/// Retain applied IDs even if an acknowledgement is lost and the API retries.
public final class AppliedControlCommands {
    private var ids: [String] = []
    public init() {}
    public func contains(_ id: String) -> Bool { ids.contains(id) }
    public func apply(id: String, operation: () throws -> Void) rethrows {
        guard !contains(id) else { return }
        try operation()
        ids.append(id)
        if ids.count > 50 { ids.removeFirst() }
    }
}

extension SyncSettings {
    /// Apply a batch to actual live values, preserving reversals at range limits.
    public mutating func adjust(field: String, steps: Int) throws {
        let amount = Double(max(-1000, min(1000, steps)))
        switch field {
        case "brightness": brightness = min(100, max(0, (brightness + amount * 5).rounded()))
        case "saturation": saturation = min(3, max(0, ((saturation + amount * 0.1) * 100).rounded() / 100))
        case "smoothing": smoothing = min(0.95, max(0, ((smoothing + amount * 0.05) * 100).rounded() / 100))
        case "crop_inset": cropInset = min(0.3, max(0, ((cropInset + amount * 0.01) * 100).rounded() / 100))
        default: throw SyncError.message("Unsupported dial setting")
        }
    }
}
