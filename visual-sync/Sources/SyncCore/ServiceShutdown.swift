import Foundation

@MainActor
public enum ServiceShutdown {
    /// Drain submitted writes before invoking the checkout-scoped stop launcher.
    /// Launch acceptance, HTTP errors and timeouts are not proof of shutdown.
    public static func stop(
        settle: () async -> Void,
        launch: () -> Bool,
        confirmedStopped: () async throws -> Bool,
        wait: () async throws -> Void = { try await Task.sleep(for: .milliseconds(250)) },
        clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) async throws {
        await settle()
        try Task.checkCancellation()
        guard launch() else { throw SyncError.message("Could not open Stop LED API. Reinstall the beta to repair its local launcher.") }
        // LaunchServices may take several seconds to cold-launch the helper.
        let deadline = clock() + 15
        for _ in 0..<60 {
            try Task.checkCancellation()
            do {
                let stopped = try await confirmedStopped()
                try Task.checkCancellation()
                if stopped { return }
            } catch {
                if error is CancellationError { throw error }
                try Task.checkCancellation()
                // A closing connection, HTTP error or timeout needs another check.
            }
            if clock() >= deadline { break }
            try await wait()
        }
        throw SyncError.message("Could not confirm the LED API stopped. Use Check API. The launcher only stops the server from its configured checkout.")
    }
}
