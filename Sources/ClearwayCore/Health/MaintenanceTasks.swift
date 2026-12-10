import Foundation

/// One maintenance chore. Descriptions are Clearway's own wording.
public struct MaintenanceTask: Sendable, Identifiable, Hashable {
    public let id: String
    public let title: String
    public let summary: String
    public let details: String
    public let symbol: String
    public let needsAdmin: Bool
    /// What runs, as shown in the info sheet.
    public let commandText: String
    /// Shell command for admin tasks (run through the password prompt).
    public let adminCommand: String?
    /// Program + args for tasks that run as the user.
    public let userProgram: (String, [String])?
    /// Nil when available; otherwise why it can't run here.
    public let unavailableReason: String?

    public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    public func hash(into h: inout Hasher) { h.combine(id) }
}

public enum MaintenanceCatalog {
    static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    public static func all() -> [MaintenanceTask] {
        let purgeBytes = max(DiskInfo.purgeable(), 1_000_000_000)
        let periodicMissing = !FileManager.default.fileExists(atPath: "/usr/sbin/periodic")
        return [
            MaintenanceTask(
                id: "dns", title: "Flush DNS cache",
                summary: "Fixes sites that won't load after a network or DNS change.",
                details: "Your Mac remembers which server each web address points to. If a site moved or your network changed, the remembered answer can be stale and pages fail to load. Clearing the cache makes macOS ask again. Nothing is deleted and nothing needs a restart.",
                symbol: "network", needsAdmin: true,
                commandText: "dscacheutil -flushcache; killall -HUP mDNSResponder",
                adminCommand: "/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder", userProgram: nil, unavailableReason: nil),
            MaintenanceTask(
                id: "spotlight", title: "Reindex Spotlight",
                summary: "Rebuilds search when Spotlight misses files or shows old ones.",
                details: "Spotlight's index for your startup disk is thrown away and rebuilt from scratch. Searching may be incomplete and your Mac a bit busier for an hour or so while it catches up. Use this when search results are clearly wrong.",
                symbol: "magnifyingglass", needsAdmin: true,
                commandText: "mdutil -E /",
                adminCommand: "/usr/bin/mdutil -E /", userProgram: nil, unavailableReason: nil),
            MaintenanceTask(
                id: "purgeable", title: "Free up purgeable space",
                summary: "Asks macOS to hand back space it's holding as purgeable.",
                details: "macOS keeps some disk space marked as purgeable, mostly local Time Machine snapshots, and only releases it when something needs room. This asks Time Machine to thin its local snapshots by up to the current purgeable amount at the highest urgency. macOS still decides what goes, so you may get back less than shown. Clearway uses tmutil rather than filling the disk with a temporary file, because filling the disk can briefly starve running apps of space.",
                symbol: "externaldrive.badge.minus", needsAdmin: true,
                commandText: "tmutil thinlocalsnapshots / \(purgeBytes) 4",
                adminCommand: "/usr/bin/tmutil thinlocalsnapshots / \(purgeBytes) 4", userProgram: nil, unavailableReason: nil),
            MaintenanceTask(
                id: "snapshots", title: "Thin Time Machine local snapshots",
                summary: "Removes as many local snapshots as macOS allows.",
                details: "Time Machine keeps hourly snapshots on your startup disk so you can restore files even when the backup drive isn't connected. They're removed automatically over time. This asks macOS to thin them all now. Backups on your external drive or network aren't touched.",
                symbol: "clock.arrow.circlepath", needsAdmin: true,
                commandText: "tmutil thinlocalsnapshots / 999999999999 4",
                adminCommand: "/usr/bin/tmutil thinlocalsnapshots / 999999999999 4", userProgram: nil, unavailableReason: nil),
            MaintenanceTask(
                id: "launchservices", title: "Rebuild Launch Services",
                summary: "Cleans up duplicate or missing apps in the \"Open With\" menu.",
                details: "Launch Services is the database that maps file types to apps. Over time it can collect entries for apps you've deleted or duplicates of ones you've updated, which show up in Finder's Open With menu. Rebuilding it re-registers the apps that are actually installed. Your default-app choices may need setting again for a few file types.",
                symbol: "square.stack", needsAdmin: false,
                commandText: "lsregister -kill -r -domain local -domain system -domain user",
                adminCommand: nil, userProgram: (lsregister, ["-kill", "-r", "-domain", "local", "-domain", "system", "-domain", "user"]),
                unavailableReason: nil),
            MaintenanceTask(
                id: "quicklook", title: "Reset Quick Look",
                summary: "Fixes blank, wrong or missing previews and thumbnails.",
                details: "Quick Look keeps a cache of thumbnails and a list of preview plug-ins. If previews show the wrong picture, stay blank, or a newly installed app's previews don't appear, resetting both makes Finder generate them fresh. Nothing else changes and no password is needed.",
                symbol: "eye", needsAdmin: false,
                commandText: "qlmanage -r cache && qlmanage -r",
                adminCommand: nil, userProgram: ("/bin/sh", ["-c", "/usr/bin/qlmanage -r cache && /usr/bin/qlmanage -r"]),
                unavailableReason: nil),
            MaintenanceTask(
                id: "memory", title: "Free up memory",
                summary: "Clears the disk cache held in memory.",
                details: "macOS keeps recently used files in memory so they open faster, and normally gives that memory back on demand. Purging empties the cache immediately. It's mostly useful right before launching something memory-hungry; things may feel slightly slower for a moment while the cache refills.",
                symbol: "memorychip", needsAdmin: true,
                commandText: "/usr/sbin/purge",
                adminCommand: "/usr/sbin/purge", userProgram: nil, unavailableReason: nil),
            MaintenanceTask(
                id: "periodic", title: "Run periodic maintenance scripts",
                summary: "Daily, weekly and monthly housekeeping scripts.",
                details: "Older versions of macOS shipped scripts that rotate logs and clear temporary files on a schedule. Newer macOS does this upkeep itself in the background and no longer includes the periodic tool.",
                symbol: "calendar.badge.clock", needsAdmin: true,
                commandText: "periodic daily weekly monthly",
                adminCommand: "/usr/sbin/periodic daily weekly monthly", userProgram: nil,
                unavailableReason: periodicMissing ? "Not included in this version of macOS. It already does this housekeeping for you." : nil),
        ]
    }

    // MARK: Persistence

    static func key(_ id: String) -> String { "maintenance.lastRun.\(id)" }

    public static func lastRun(_ id: String) -> Date? {
        UserDefaults.standard.object(forKey: key(id)) as? Date
    }

    public static func markRun(_ id: String, at date: Date = Date()) {
        UserDefaults.standard.set(date, forKey: key(id))
    }

    /// Tasks not run from Clearway in the last 30 days (and available on this Mac).
    public static func recommended(now: Date = Date()) -> [MaintenanceTask] {
        all().filter { t in
            guard t.unavailableReason == nil else { return false }
            guard let d = lastRun(t.id) else { return true }
            return now.timeIntervalSince(d) > 30 * 86400
        }
    }

    /// Runs tasks. Admin commands are combined so the password is asked for once.
    /// Returns the ids that succeeded and an error message if any failed.
    public static func run(_ tasks: [MaintenanceTask]) async -> (succeeded: [String], error: String?) {
        let runnable = tasks.filter { $0.unavailableReason == nil }
        var ok: [String] = []
        var err: String?
        for t in runnable where !t.needsAdmin {
            if let (p, a) = t.userProgram {
                let r = await Shell.runAsync(p, a, timeout: 600)
                if r.ok { ok.append(t.id) } else { err = "\(t.title) failed: \(r.error.isEmpty ? "exit \(r.status)" : r.error)" }
            }
        }
        let admin = runnable.filter { $0.needsAdmin && $0.adminCommand != nil }
        if !admin.isEmpty {
            // Each command reports its own status so one failure doesn't hide the rest.
            let script = admin.map { "if \($0.adminCommand!) >/dev/null 2>&1; then echo OK:\($0.id); fi" }.joined(separator: "; ")
            let r = await Shell.runAsAdmin(script)
            if r.ok || !r.output.isEmpty {
                let done = r.output.components(separatedBy: .newlines).compactMap { $0.hasPrefix("OK:") ? String($0.dropFirst(3)) : nil }
                ok += done
                let failed = admin.filter { !done.contains($0.id) }
                if !failed.isEmpty { err = "Didn't finish: " + failed.map(\.title).joined(separator: ", ") }
            } else {
                err = r.error.contains("-128") ? "Cancelled." : "Couldn't get administrator rights."
            }
        }
        let now = Date()
        for id in ok { markRun(id, at: now) }
        return (ok, err)
    }
}
