import Foundation
import ScreenCaptureKit
import CoreGraphics
import SyncCore

struct CaptureSource: Identifiable {
    let id: String
    let label: String
    let size: CGSize
    let filter: SCContentFilter
    let reference: SourceReference
}

@MainActor
final class CaptureService {
    func sources() async throws -> [CaptureSource] {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let displays = content.displays.enumerated().map { index, display in
            CaptureSource(id: "display:\(display.displayID)",
                label: "Display \(index + 1) · \(display.width) × \(display.height)",
                size: CGSize(width: display.width, height: display.height),
                filter: SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: []),
                reference: SourceReference(kind: "display", identifier: "display:\(display.displayID)",
                    title: "Display \(index + 1) · \(display.width) × \(display.height)"))
        }
        let windows = content.windows.filter {
            $0.isOnScreen && $0.frame.width > 80 && $0.frame.height > 60
                && $0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier
                && !($0.title ?? "").isEmpty
        }.map { window in
            CaptureSource(id: "window:\(window.windowID)",
                label: "\(window.owningApplication?.applicationName ?? "App") — \(window.title ?? "Window")",
                size: window.frame.size,
                filter: SCContentFilter(desktopIndependentWindow: window),
                reference: SourceReference(kind: "window", identifier: "window:\(window.windowID)",
                    title: window.title ?? "Window", application: window.owningApplication?.bundleIdentifier ?? window.owningApplication?.applicationName ?? "Unknown"))
        }.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
        return displays + windows
    }

    func image(from source: CaptureSource) async throws -> CGImage {
        let configuration = SCStreamConfiguration()
        let scale = min(192 / max(1, source.size.width), 108 / max(1, source.size.height))
        configuration.width = max(2, Int(source.size.width * scale))
        configuration.height = max(2, Int(source.size.height * scale))
        configuration.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: source.filter, configuration: configuration)
    }

    func refreshedSource(_ id: String) async throws -> CaptureSource? {
        try await sources().first { $0.id == id }
    }
}
