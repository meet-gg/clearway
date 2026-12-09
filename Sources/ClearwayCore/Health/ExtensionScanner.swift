import Foundation

public struct AddOn: Sendable, Hashable, Identifiable {
    public var id: String { category.rawValue + "|" + (url?.path ?? identifier) }
    public enum Category: String, Sendable, CaseIterable {
        case safari = "Safari extensions"
        case chromium = "Chrome, Brave, Edge & Arc"
        case firefox = "Firefox add-ons"
        case appExtensions = "App extensions"
        case quickLook = "Quick Look plug-ins"
        case spotlight = "Spotlight importers"
        case internetPlugins = "Internet plug-ins"
        case inputMethods = "Input methods"
        case screenSavers = "Screen savers"
        case prefPanes = "Preference panes"

        public var symbol: String {
            switch self {
            case .safari: return "safari"
            case .chromium: return "globe"
            case .firefox: return "flame"
            case .appExtensions: return "square.stack.3d.up"
            case .quickLook: return "eye"
            case .spotlight: return "magnifyingglass"
            case .internetPlugins: return "powerplug"
            case .inputMethods: return "keyboard"
            case .screenSavers: return "sparkles.tv"
            case .prefPanes: return "gearshape"
            }
        }

        public var explanation: String {
            switch self {
            case .safari: return "Add-ons that run inside Safari. Turn them off in Safari › Settings › Extensions, or remove the app that ships them."
            case .chromium: return "Extensions installed in Chromium-based browsers. Quit the browser before moving one to the Trash, or remove it from the browser's extensions page."
            case .firefox: return "Add-ons you installed in a Firefox profile."
            case .appExtensions: return "Share menu items, Finder sync, widgets and other extensions that third-party apps add to macOS."
            case .quickLook: return "Legacy plug-ins that render previews when you press Space in Finder."
            case .spotlight: return "Importers that teach Spotlight how to read a file type."
            case .internetPlugins: return "Old browser plug-ins. Modern browsers no longer load most of these."
            case .inputMethods: return "Extra keyboard input sources."
            case .screenSavers: return "Screen savers you or an app installed."
            case .prefPanes: return "Third-party panes that appear at the bottom of System Settings."
            }
        }
    }

    public var category: Category
    public var name: String
    public var identifier: String
    public var host: String          // browser or parent app
    public var version: String
    public var size: Int64
    public var url: URL?             // folder/bundle on disk
    public var iconURL: URL?         // image file (browser extensions)
    public var appURL: URL?          // for icons from a parent app
    public var hostBundleID: String? // browser bundle id, to check it's closed before trashing

    /// True if it lives in the user's own Library and can be trashed without admin rights.
    public var isUserItem: Bool {
        guard let p = url?.path else { return false }
        return p.hasPrefix(FileSizer.home.path + "/")
    }
}

public enum ExtensionScanner {
    public static func scanAll() -> [AddOn] {
        var out: [AddOn] = []
        out += pluginKit()
        out += chromium()
        out += firefox()
        out += folders()
        return out
    }

    // MARK: pluginkit (Safari + app extensions)

    static let friendlySDK: [String: String] = [
        "com.apple.share-services": "Share menu",
        "com.apple.FinderSync": "Finder sync",
        "com.apple.widgetkit-extension": "Widget",
        "com.apple.widget-extension": "Widget",
        "com.apple.quicklook.preview": "Quick Look preview",
        "com.apple.quicklook.thumbnail": "Quick Look thumbnail",
        "com.apple.spotlight.index": "Spotlight",
        "com.apple.services": "Services",
        "com.apple.ui-services": "Actions",
        "com.apple.photo-editing": "Photos editing",
        "com.apple.fileprovider-nonui": "File provider",
        "com.apple.textinputmethod-services": "Input method",
        "com.apple.screensaver": "Screen saver",
        "com.apple.Safari.content-blocker": "Safari content blocker",
    ]

    static func pluginKit() -> [AddOn] {
        let r = Shell.run("/usr/bin/pluginkit", ["-mAvvv"], timeout: 30)
        guard r.ok else { return [] }
        let records = PluginKitParser.parse(r.output)
        var out: [AddOn] = []
        for p in records {
            guard let path = p.path else { continue }
            if path.hasPrefix("/System/") || p.identifier.hasPrefix("com.apple.") { continue }
            if let pb = p.parentBundle, pb.hasPrefix("/System/") { continue }
            let sdk = p.sdk ?? ""
            let isSafari = sdk == "com.apple.Safari.web-extension" || sdk == "com.apple.Safari.extension" || sdk == "com.apple.Safari.content-blocker"
            let isUseful = isSafari || friendlySDK[sdk] != nil
            guard isUseful else { continue }
            let url = URL(fileURLWithPath: path)
            let parent = p.parentBundle.map { URL(fileURLWithPath: $0) }
            let hostName = p.parentName ?? parent?.deletingPathExtension().lastPathComponent ?? ""
            out.append(AddOn(category: isSafari ? .safari : .appExtensions,
                             name: p.displayName ?? url.deletingPathExtension().lastPathComponent,
                             identifier: p.identifier,
                             host: isSafari ? "Safari · \(hostName)" : "\(friendlySDK[sdk] ?? sdk) · \(hostName)",
                             version: p.version ?? "", size: FileSizer.size(of: url, excluding: []), url: url,
                             appURL: parent ?? url))
        }
        // pluginkit can list the same extension twice (different elections); keep one per path.
        var seen = Set<String>()
        return out.filter { seen.insert($0.url?.path ?? $0.identifier).inserted }
    }

    // MARK: Chromium browsers

    static let chromiumBrowsers: [(name: String, dir: String, bundle: String)] = [
        ("Chrome", "~/Library/Application Support/Google/Chrome", "com.google.Chrome"),
        ("Chrome Beta", "~/Library/Application Support/Google/Chrome Beta", "com.google.Chrome.beta"),
        ("Brave", "~/Library/Application Support/BraveSoftware/Brave-Browser", "com.brave.Browser"),
        ("Edge", "~/Library/Application Support/Microsoft Edge", "com.microsoft.edgemac"),
        ("Arc", "~/Library/Application Support/Arc/User Data", "company.thebrowser.Browser"),
        ("Vivaldi", "~/Library/Application Support/Vivaldi", "com.vivaldi.Vivaldi"),
        ("Chromium", "~/Library/Application Support/Chromium", "org.chromium.Chromium"),
    ]

    static func chromium() -> [AddOn] {
        let fm = FileManager.default
        var out: [AddOn] = []
        for b in chromiumBrowsers {
            let root = FileSizer.url(b.dir)
            guard let profiles = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { continue }
            let profileDirs = profiles.filter { $0.lastPathComponent == "Default" || $0.lastPathComponent.hasPrefix("Profile ") }
            for profile in profileDirs {
                let extRoot = profile.appendingPathComponent("Extensions")
                guard let ids = try? fm.contentsOfDirectory(at: extRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
                for idDir in ids {
                    guard let versions = try? fm.contentsOfDirectory(at: idDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]),
                          let latest = versions.max(by: { Versions.compare($0.lastPathComponent, $1.lastPathComponent) == .orderedAscending }),
                          let m = ChromeManifest.read(versionDir: latest) else { continue }
                    let profileLabel = profileDirs.count > 1 ? " (\(profile.lastPathComponent))" : ""
                    out.append(AddOn(category: .chromium, name: m.name, identifier: idDir.lastPathComponent,
                                     host: b.name + profileLabel, version: m.version,
                                     size: FileSizer.size(of: idDir, excluding: []), url: idDir, iconURL: m.icon,
                                     hostBundleID: b.bundle))
                }
            }
        }
        return out
    }

    // MARK: Firefox

    static func firefox() -> [AddOn] {
        let root = FileSizer.url("~/Library/Application Support/Firefox/Profiles")
        guard let profiles = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        var out: [AddOn] = []
        for p in profiles {
            guard let d = try? Data(contentsOf: p.appendingPathComponent("extensions.json")),
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let addons = j["addons"] as? [[String: Any]] else { continue }
            for a in addons where (a["type"] as? String) == "extension" && (a["location"] as? String) == "app-profile" {
                let name = ((a["defaultLocale"] as? [String: Any])?["name"] as? String) ?? (a["id"] as? String) ?? "Add-on"
                let path = (a["path"] as? String).map { URL(fileURLWithPath: $0) }
                out.append(AddOn(category: .firefox, name: name, identifier: a["id"] as? String ?? name,
                                 host: "Firefox (\(p.lastPathComponent.components(separatedBy: ".").last ?? "profile"))",
                                 version: a["version"] as? String ?? "", size: path.map { FileSizer.size(of: $0, excluding: []) } ?? 0,
                                 url: path, hostBundleID: "org.mozilla.firefox"))
            }
        }
        return out
    }

    // MARK: Library folders

    static func folders() -> [AddOn] {
        let table: [(AddOn.Category, String, Set<String>)] = [
            (.quickLook, "QuickLook", ["qlgenerator"]),
            (.spotlight, "Spotlight", ["mdimporter"]),
            (.internetPlugins, "Internet Plug-Ins", ["plugin", "webplugin"]),
            (.inputMethods, "Input Methods", ["app", "bundle", "inputplugin"]),
            (.screenSavers, "Screen Savers", ["saver", "qtz"]),
            (.prefPanes, "PreferencePanes", ["prefPane"]),
        ]
        var out: [AddOn] = []
        for (cat, folder, exts) in table {
            for base in ["~/Library", "/Library"] {
                let dir = FileSizer.url(base).appendingPathComponent(folder)
                guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
                for item in items where exts.contains(item.pathExtension) {
                    let info = Bundle(url: item)?.infoDictionary ?? [:]
                    let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String) ?? ""
                    let name = (info["CFBundleName"] as? String) ?? item.deletingPathExtension().lastPathComponent
                    out.append(AddOn(category: cat, name: name, identifier: (info["CFBundleIdentifier"] as? String) ?? item.path,
                                     host: base == "~/Library" ? "Your Library" : "All users", version: version,
                                     size: FileSizer.size(of: item, excluding: []), url: item, appURL: item))
                }
            }
        }
        return out
    }
}
