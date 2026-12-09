import Foundation

// MARK: - Background Task Management (sfltool dumpbtm)

/// One record from `sfltool dumpbtm`.
public struct BTMItem: Sendable, Hashable, Identifiable {
    public var id: String { uid + ":" + identifier + ":" + name }
    public var uid: String
    public var name: String
    public var developer: String?
    public var type: String          // "app", "login item", "legacy agent", "daemon"…
    public var enabled: Bool
    public var identifier: String
    public var url: String?
    public var executable: String?
    public var bundleID: String?
    public var parent: String?

    public var isLoginItem: Bool { type == "app" || type == "login item" }
    public var isBackgroundItem: Bool { type.contains("agent") || type.contains("daemon") }
}

public enum BTMParser {
    /// Parses the human-readable dump. Unknown lines are ignored, so format drift degrades gracefully.
    public static func parse(_ text: String) -> [BTMItem] {
        var items: [BTMItem] = []
        var uid = ""
        var fields: [String: String] = [:]

        func flush() {
            defer { fields = [:] }
            guard let name = fields["Name"], let rawType = fields["Type"] else { return }
            let type = rawType.components(separatedBy: " (").first?.trimmingCharacters(in: .whitespaces) ?? rawType
            let disp = fields["Disposition"] ?? ""
            let enabled = disp.contains("[enabled")
            func clean(_ k: String) -> String? {
                guard let v = fields[k], v != "(null)", !v.isEmpty else { return nil }
                return v
            }
            items.append(BTMItem(uid: uid, name: name, developer: clean("Developer Name"), type: type, enabled: enabled,
                                 identifier: clean("Identifier") ?? name, url: clean("URL"), executable: clean("Executable Path"),
                                 bundleID: clean("Bundle Identifier"), parent: clean("Parent Identifier")))
        }

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Records for UID") {
                flush()
                uid = line.replacingOccurrences(of: "Records for UID", with: "").components(separatedBy: ":").first?
                    .trimmingCharacters(in: .whitespaces) ?? ""
                continue
            }
            if line.hasPrefix("#"), line.hasSuffix(":"), !raw.hasPrefix("    #") {
                // " #12:" starts a new item. Embedded identifier lists use deeper indentation.
                flush(); continue
            }
            guard let colon = line.range(of: ": ") else { continue }
            let key = String(line[..<colon.lowerBound])
            let value = String(line[colon.upperBound...]).trimmingCharacters(in: .whitespaces)
            if fields[key] == nil { fields[key] = value }
        }
        flush()
        return items
    }
}

// MARK: - pluginkit

public struct PluginRecord: Sendable, Hashable, Identifiable {
    public var id: String { identifier + "|" + (path ?? "") }
    public var identifier: String
    public var version: String?
    public var path: String?
    public var sdk: String?
    public var parentBundle: String?
    public var displayName: String?
    public var parentName: String?
}

public enum PluginKitParser {
    /// Parses `pluginkit -mAvvv` output: a header line "   com.x.y(1.2)" followed by "Key = Value" lines.
    public static func parse(_ text: String) -> [PluginRecord] {
        var out: [PluginRecord] = []
        var cur: PluginRecord?
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("(") { continue }
            if let eq = line.range(of: " = ") {
                let k = line[..<eq.lowerBound].trimmingCharacters(in: .whitespaces)
                let v = String(line[eq.upperBound...])
                switch k {
                case "Path": cur?.path = v
                case "SDK": cur?.sdk = v
                case "Parent Bundle": cur?.parentBundle = v
                case "Display Name": cur?.displayName = v
                case "Parent Name": cur?.parentName = v
                default: break
                }
                continue
            }
            // Header. Optional election prefix ("+", "-", "!", "=") before the identifier.
            if let c = cur { out.append(c) }
            var header = line
            if let f = header.first, "+-!=?".contains(f) { header = String(header.dropFirst()).trimmingCharacters(in: .whitespaces) }
            var ident = header, version: String?
            if let open = header.lastIndex(of: "("), header.hasSuffix(")") {
                ident = String(header[..<open])
                version = String(header[header.index(after: open)..<header.index(before: header.endIndex)])
            }
            cur = PluginRecord(identifier: ident, version: version)
        }
        if let c = cur { out.append(c) }
        return out
    }
}

// MARK: - Chromium extension manifests

public enum ChromeManifest {
    /// Resolves "__MSG_key__" using a locale messages dictionary ({"key": {"message": "…"}}).
    /// Keys are matched case-insensitively, as Chrome does.
    public static func resolve(_ value: String, messages: [String: Any]) -> String {
        guard value.hasPrefix("__MSG_"), value.hasSuffix("__"), value.count > 8 else { return value }
        let key = String(value.dropFirst(6).dropLast(2)).lowercased()
        for (k, v) in messages where k.lowercased() == key {
            if let d = v as? [String: Any], let m = d["message"] as? String { return m }
        }
        return value
    }

    /// Reads name/version/icon from an unpacked extension version folder.
    public static func read(versionDir: URL) -> (name: String, version: String, icon: URL?, description: String)? {
        guard let data = try? Data(contentsOf: versionDir.appendingPathComponent("manifest.json")),
              let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var messages: [String: Any] = [:]
        let locales = [m["default_locale"] as? String, "en", "en_US"].compactMap { $0 }
        for loc in locales {
            let f = versionDir.appendingPathComponent("_locales/\(loc)/messages.json")
            if let d = try? Data(contentsOf: f), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                messages = j; break
            }
        }
        let rawName = (m["name"] as? String) ?? (m["short_name"] as? String) ?? versionDir.deletingLastPathComponent().lastPathComponent
        var name = resolve(rawName, messages: messages)
        if name.hasPrefix("__MSG_"), let s = m["short_name"] as? String { name = resolve(s, messages: messages) }
        let desc = resolve((m["description"] as? String) ?? "", messages: messages)
        var icon: URL?
        if let icons = m["icons"] as? [String: Any] {
            let best = icons.compactMap { (k, v) -> (Int, String)? in
                guard let s = v as? String, let n = Int(k) else { return nil }
                return (n, s)
            }.max { $0.0 < $1.0 }
            if let best { icon = versionDir.appendingPathComponent(best.1) }
        }
        return (name, (m["version"] as? String) ?? "", icon, desc)
    }
}
