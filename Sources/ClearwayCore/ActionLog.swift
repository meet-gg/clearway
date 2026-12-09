import Foundation
import Combine

/// Persistent history of everything removed, plus counters for My Activity.
@MainActor
public final class ActionLog: ObservableObject {
    public static let shared = ActionLog()

    @Published public private(set) var records: [RemovalRecord] = []
    /// Generic counters, e.g. "filesCheckedForMalware", "maintenanceRuns".
    @Published public private(set) var counters: [String: Int64] = [:]
    /// Daily free-space samples for the activity chart.
    @Published public private(set) var freeSpaceHistory: [DatedValue] = []

    public struct DatedValue: Codable, Hashable, Sendable {
        public var date: Date
        public var value: Int64
    }

    private struct Stored: Codable {
        var records: [RemovalRecord]
        var counters: [String: Int64]
        var freeSpaceHistory: [DatedValue]?
    }

    nonisolated public static var supportDir: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Clearway", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private var file: URL { Self.supportDir.appendingPathComponent("history.json") }

    private init() {
        if let data = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Stored.self, from: data) {
            records = s.records
            counters = s.counters
            freeSpaceHistory = s.freeSpaceHistory ?? []
        }
        // Keep about a month of history.
        let cutoff = Date().addingTimeInterval(-31 * 86400)
        records.removeAll { $0.date < cutoff }
    }

    public func add(_ new: [RemovalRecord]) {
        guard !new.isEmpty else { return }
        records.insert(contentsOf: new, at: 0)
        save()
    }

    public func markRestored(_ id: UUID) {
        if let i = records.firstIndex(where: { $0.id == id }) { records[i].restored = true; save() }
    }

    public func increment(_ key: String, by n: Int64 = 1) {
        counters[key, default: 0] += n
        save()
    }

    public func sampleFreeSpace(_ bytes: Int64) {
        let day = Calendar.current.startOfDay(for: Date())
        if let last = freeSpaceHistory.last, Calendar.current.isDate(last.date, inSameDayAs: day) {
            freeSpaceHistory[freeSpaceHistory.count - 1].value = bytes
        } else {
            freeSpaceHistory.append(DatedValue(date: day, value: bytes))
        }
        if freeSpaceHistory.count > 90 { freeSpaceHistory.removeFirst(freeSpaceHistory.count - 90) }
        save()
    }

    public var totalFreed: Int64 { records.filter { !$0.restored }.reduce(0) { $0 + $1.size } }

    private func save() {
        let s = Stored(records: records, counters: counters, freeSpaceHistory: freeSpaceHistory)
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: file, options: .atomic) }
    }
}
