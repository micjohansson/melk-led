import Foundation

/// Retries capture only. Light/API failures must never enter this loop.
@MainActor
public enum CaptureRetry {
    public static func frame<T>(
        capture: () async throws -> T,
        isRetryable: (Error) -> Bool,
        paused: (Error) -> Void,
        wait: () async throws -> Void = { try await Task.sleep(for: .seconds(1)) }
    ) async throws -> (value: T, recovered: Bool) {
        var recovered = false
        while true {
            try Task.checkCancellation()
            do {
                let value = try await capture()
                // Stop may have arrived while a non-cancellable capture completed.
                try Task.checkCancellation()
                return (value, recovered)
            } catch {
                try Task.checkCancellation()
                guard !(error is CancellationError), isRetryable(error) else { throw error }
                recovered = true
                paused(error)
                try Task.checkCancellation()
                try await wait()
            }
        }
    }
}
