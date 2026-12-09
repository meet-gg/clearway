import SwiftUI
import ClearwayCore

/// App-wide state shared between pages: selection, sidebar badges, toasts.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var selection: Tool = {
        // `--tool cleanUp` opens a specific page (handy for testing and screenshots).
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--tool"), i + 1 < args.count, let t = Tool(rawValue: args[i + 1]) { return t }
        return .overview
    }()
    /// Optional size badges shown next to sidebar items (e.g. Clean Up: 10.7 GB).
    @Published var badges: [Tool: Int64] = [:]
    @Published var toast: Toast?
    @Published var showCommandBar = false
    @Published var disk = DiskInfo.startup()

    struct Toast: Identifiable {
        let id = UUID()
        var message: String
        var undo: (() async -> Void)?
    }

    func refreshDisk() {
        disk = DiskInfo.startup()
        ActionLog.shared.sampleFreeSpace(disk.free)
    }

    /// Shows the post-removal banner with Undo (puts every record back).
    func showRemoved(_ outcome: TrashOutcome) {
        refreshDisk()
        guard !outcome.records.isEmpty else {
            if let f = outcome.failures.first { toast = Toast(message: "Couldn't move \(f.0.lastPathComponent): \(f.1)") }
            return
        }
        let records = outcome.records
        var msg = "Moved \(records.count) item\(records.count == 1 ? "" : "s") to the Trash · \(Format.bytes(outcome.freed)) freed"
        if !outcome.failures.isEmpty { msg += " · \(outcome.failures.count) skipped" }
        toast = Toast(message: msg, undo: {
            for r in records { _ = await TrashService.putBack(r) }
            await MainActor.run { AppState.shared.refreshDisk() }
        })
    }

    func show(_ message: String) { toast = Toast(message: message) }
}
