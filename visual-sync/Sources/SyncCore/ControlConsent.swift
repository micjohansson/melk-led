import Foundation

/// Explicit local approval only; a URL must never grant automation access.
public final class ControlConsent {
    private let defaults: UserDefaults
    private let key = "rememberSyncAPIControl"
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public var remembered: Bool {
        get { defaults.bool(forKey: key) }
        set { defaults.set(newValue, forKey: key) }
    }
    public func permitsSetup(_ url: URL) -> Bool {
        remembered && Self.matches(url, host: "setup")
    }
    public static func isStopAPI(_ url: URL) -> Bool { matches(url, host: "stop-api") }
    private static func matches(_ url: URL, host: String) -> Bool {
        url.scheme == "melkvisualsync" && url.host == host
            && (url.path.isEmpty || url.path == "/") && url.query == nil
            && url.fragment == nil && url.user == nil && url.password == nil && url.port == nil
    }
}
