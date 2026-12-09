import Foundation
import CoreWLAN

/// Chromium-based browsers and where they keep their data.
public struct ChromiumBrowser: Sendable {
    public let name: String
    public let bundleID: String
    /// Under ~/Library/Application Support.
    public let support: String
    /// Under ~/Library/Caches.
    public let caches: String

    public var supportURL: URL { FileSizer.url("~/Library/Application Support/" + support) }

    /// "Default", "Profile 1"… (any folder holding a Preferences file).
    public func profiles() -> [URL] {
        let kids = (try? FileManager.default.contentsOfDirectory(at: supportURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return kids.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("Preferences").path) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

public enum Browsers {
    public static let chromium: [ChromiumBrowser] = [
        ChromiumBrowser(name: "Chrome", bundleID: "com.google.Chrome", support: "Google/Chrome", caches: "Google/Chrome"),
        ChromiumBrowser(name: "Brave", bundleID: "com.brave.Browser", support: "BraveSoftware/Brave-Browser", caches: "BraveSoftware/Brave-Browser"),
        ChromiumBrowser(name: "Edge", bundleID: "com.microsoft.edgemac", support: "Microsoft Edge", caches: "Microsoft Edge"),
        ChromiumBrowser(name: "Arc", bundleID: "company.thebrowser.Browser", support: "Arc/User Data", caches: "Arc/User Data"),
        ChromiumBrowser(name: "Vivaldi", bundleID: "com.vivaldi.Vivaldi", support: "Vivaldi", caches: "Vivaldi"),
    ]
    public static let safariID = "com.apple.Safari"
    public static let firefoxID = "org.mozilla.firefox"

    public static func firefoxProfiles() -> [URL] {
        let root = FileSizer.url("~/Library/Application Support/Firefox/Profiles")
        return ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

/// One clearable trace, e.g. "Chrome · Cookies".
public struct PrivacyItem: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable { case history, cookies, autofill, cache, downloads, recents }
    public var id: String { group + "/" + title }
    public var group: String
    public var kind: Kind
    public var title: String
    public var detail: String
    public var consequence: String
    public var symbol: String
    public var files: [URL]
    public var size: Int64
    /// The browser that owns it, for the "Quit X" check.
    public var appBundleID: String?
    public var appName: String?
    /// History and cookies are locked while the browser runs; caches aren't.
    public var blockedWhileRunning: Bool
    /// Shown instead of a checkbox when it can't be cleared here.
    public var note: String?

    public var clearable: Bool { note == nil && !files.isEmpty }
}

public enum PrivacyScanner {
    static func existing(_ urls: [URL]) -> [URL] { urls.filter { FileManager.default.fileExists(atPath: $0.path) } }
    static func size(_ urls: [URL]) -> Int64 { urls.reduce(0) { $0 + FileSizer.size(of: $1, excluding: []) } }
    static func withJournals(_ u: URL) -> [URL] {
        [u, URL(fileURLWithPath: u.path + "-journal"), URL(fileURLWithPath: u.path + "-wal"), URL(fileURLWithPath: u.path + "-shm")]
    }

    static func item(_ group: String, _ kind: PrivacyItem.Kind, _ urls: [URL], app: String?, appName: String?, note: String? = nil) -> PrivacyItem? {
        let files = existing(urls)
        if files.isEmpty && note == nil { return nil }
        let (title, detail, consequence, symbol): (String, String, String, String) = {
            switch kind {
            case .history: return ("Browsing history", "The list of pages you've visited.", "Address-bar suggestions start fresh.", "clock.arrow.circlepath")
            case .cookies: return ("Cookies", "Small files sites use to remember you and track visits.", "Signs you out of websites.", "circle.hexagongrid")
            case .autofill: return ("Autofill form data", "Names, addresses and other entries saved from forms.", "Forms won't be filled in for you until you type them again. Saved passwords stay.", "character.cursor.ibeam")
            case .cache: return ("Cache", "Copies of pages and images kept to load sites faster.", "Sites load a little slower the first time.", "archivebox")
            case .downloads: return ("Download history", "The list of files you've downloaded (the files stay).", "The Downloads list in the browser is emptied.", "arrow.down.circle")
            case .recents: return ("Recent items", "Recently opened files, apps and servers listed by macOS.", "Recent lists in the Apple menu, Finder and apps are emptied. macOS rebuilds them as you work.", "clock")
            }
        }()
        let total = size(files)
        if note == nil && total == 0 { return nil }
        let blocked = kind == .history || kind == .cookies || kind == .autofill || kind == .downloads
        return PrivacyItem(group: group, kind: kind, title: title, detail: detail, consequence: consequence, symbol: symbol,
                           files: files, size: total, appBundleID: app, appName: appName,
                           blockedWhileRunning: blocked && app != nil, note: note)
    }

    /// Finds browser traces and recent-item lists. Blocking.
    public static func scan() -> [PrivacyItem] {
        var out: [PrivacyItem] = []
        let fm = FileManager.default

        // Safari
        let safariDir = FileSizer.url("~/Library/Safari")
        let safariReadable = (try? fm.contentsOfDirectory(atPath: safariDir.path)) != nil
        let s = Browsers.safariID
        let safariCache = [FileSizer.url("~/Library/Caches/com.apple.Safari"),
                           FileSizer.url("~/Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari")]
        if safariReadable {
            out += [
                item("Safari", .history, withJournals(safariDir.appendingPathComponent("History.db")), app: s, appName: "Safari"),
                item("Safari", .cookies, [FileSizer.url("~/Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies"),
                                          FileSizer.url("~/Library/Cookies/Cookies.binarycookies")], app: s, appName: "Safari"),
                item("Safari", .downloads, [safariDir.appendingPathComponent("Downloads.plist")], app: s, appName: "Safari"),
                item("Safari", .cache, safariCache, app: s, appName: "Safari"),
            ].compactMap { $0 }
        } else {
            let note = "Needs Full Disk Access to read Safari's data."
            out += [item("Safari", .history, [], app: s, appName: "Safari", note: note),
                    item("Safari", .cookies, [], app: s, appName: "Safari", note: note)].compactMap { $0 }
            if let c = item("Safari", .cache, safariCache, app: s, appName: "Safari") { out.append(c) }
        }

        // Chromium family
        for b in Browsers.chromium {
            let profiles = b.profiles()
            guard !profiles.isEmpty else { continue }
            var hist: [URL] = [], cookies: [URL] = [], web: [URL] = [], cache: [URL] = []
            for p in profiles {
                hist += withJournals(p.appendingPathComponent("History"))
                cookies += withJournals(p.appendingPathComponent("Cookies")) + withJournals(p.appendingPathComponent("Network/Cookies"))
                web += withJournals(p.appendingPathComponent("Web Data"))
                cache += [p.appendingPathComponent("Cache"), p.appendingPathComponent("Code Cache"),
                          FileSizer.url("~/Library/Caches/\(b.caches)/\(p.lastPathComponent)")]
            }
            let multi = profiles.count > 1 ? " (\(profiles.count) profiles)" : ""
            for (k, urls) in [(PrivacyItem.Kind.history, hist), (.cookies, cookies), (.autofill, web), (.cache, cache)] {
                if var it = item(b.name, k, urls, app: b.bundleID, appName: b.name) { it.detail += multi; out.append(it) }
            }
        }

        // Firefox
        let ff = Browsers.firefoxProfiles()
        if !ff.isEmpty {
            var cookies: [URL] = [], forms: [URL] = [], cache: [URL] = [], places: [URL] = []
            for p in ff {
                cookies += withJournals(p.appendingPathComponent("cookies.sqlite"))
                forms += withJournals(p.appendingPathComponent("formhistory.sqlite"))
                places.append(p.appendingPathComponent("places.sqlite"))
                cache.append(FileSizer.url("~/Library/Caches/Firefox/Profiles/\(p.lastPathComponent)/cache2"))
            }
            let f = Browsers.firefoxID
            out += [
                existing(places).isEmpty ? nil : item("Firefox", .history, [], app: f, appName: "Firefox",
                                                      note: "Firefox keeps history in the same file as your bookmarks, so clear it from Firefox (History › Clear Recent History)."),
                item("Firefox", .cookies, cookies, app: f, appName: "Firefox"),
                item("Firefox", .autofill, forms, app: f, appName: "Firefox"),
                item("Firefox", .cache, cache, app: f, appName: "Firefox"),
            ].compactMap { $0 }
        }

        // Recent items
        let sfl = FileSizer.url("~/Library/Application Support/com.apple.sharedfilelist")
        if (try? fm.contentsOfDirectory(atPath: sfl.path)) != nil, let e = fm.enumerator(at: sfl, includingPropertiesForKeys: nil) {
            let files = e.compactMap { $0 as? URL }.filter { ["sfl2", "sfl3", "sfl4"].contains($0.pathExtension) }
            if let it = item("Recent items", .recents, files, app: nil, appName: nil) { out.append(it) }
        } else {
            if let it = item("Recent items", .recents, [], app: nil, appName: nil, note: "Needs Full Disk Access to read macOS's recent-item lists.") { out.append(it) }
        }
        return out
    }
}

/// Saved (preferred) Wi-Fi networks.
public enum WiFiNetworks {
    public static func device() -> String? {
        ProtectionParsers.wifiDevice(Shell.run("/usr/sbin/networksetup", ["-listallhardwareports"]).output)
    }

    public static func saved(device: String) -> [String] {
        ProtectionParsers.preferredNetworks(Shell.run("/usr/sbin/networksetup", ["-listpreferredwirelessnetworks", device]).output)
    }

    /// Best-effort: newer macOS hides the SSID from apps without Location access.
    public static func current(device: String) -> String? {
        if let n = ProtectionParsers.currentNetwork(Shell.run("/usr/sbin/networksetup", ["-getairportnetwork", device]).output) { return n }
        if let n = CWWiFiClient.shared().interface(withName: device)?.ssid(), !n.isEmpty { return n }
        let summary = Shell.run("/usr/sbin/ipconfig", ["getsummary", device]).output
        for line in summary.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("SSID : ") {
                let v = String(t.dropFirst(7))
                if v != "<redacted>" && !v.isEmpty { return v }
            }
        }
        return nil
    }

    /// True while Wi-Fi is associated with some network (even if its name is hidden from us).
    public static func isAssociated(device: String) -> Bool {
        CWWiFiClient.shared().interface(withName: device)?.wlanChannel() != nil
    }

    /// Asks for an admin password and forgets one network.
    public static func remove(_ ssid: String, device: String) async -> ShellResult {
        await Shell.runAsAdmin("/usr/sbin/networksetup -removepreferredwirelessnetwork \(Shell.quote(device)) \(Shell.quote(ssid))")
    }
}
