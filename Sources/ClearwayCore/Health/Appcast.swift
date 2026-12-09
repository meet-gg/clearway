import Foundation

/// The newest release found in a Sparkle appcast feed.
public struct AppcastRelease: Sendable, Equatable {
    public var shortVersion: String?
    public var version: String?
    public var downloadURL: URL?
    public var title: String?

    /// The version to show and compare: the marketing version if present, else the build version.
    public var displayVersion: String { shortVersion ?? version ?? "" }
}

/// Minimal Sparkle appcast reader (RSS with the sparkle namespace).
public enum Appcast {
    /// Parses the feed and returns the item with the highest version, or nil.
    public static func newest(in data: Data) -> AppcastRelease? {
        let d = Delegate()
        let p = XMLParser(data: data)
        p.shouldProcessNamespaces = false
        p.delegate = d
        _ = p.parse()
        let usable = d.items.filter { !$0.displayVersion.isEmpty }
        return usable.max { a, b in
            // Prefer the marketing version for ordering; fall back to the build number.
            let c = Versions.compare(a.displayVersion, b.displayVersion)
            if c != .orderedSame { return c == .orderedAscending }
            return Versions.compare(a.version ?? "", b.version ?? "") == .orderedAscending
        }
    }

    public static func newest(in xml: String) -> AppcastRelease? { newest(in: Data(xml.utf8)) }

    private final class Delegate: NSObject, XMLParserDelegate {
        var items: [AppcastRelease] = []
        private var current: AppcastRelease?
        private var text = ""
        private var skipItem = false

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            text = ""
            switch name {
            case "item":
                current = AppcastRelease()
                skipItem = false
            case "enclosure":
                guard current != nil else { return }
                if let s = attributes["sparkle:shortVersionString"], current?.shortVersion == nil { current?.shortVersion = s }
                if let v = attributes["sparkle:version"], current?.version == nil { current?.version = v }
                if let u = attributes["url"], let url = URL(string: u) { current?.downloadURL = url }
                // Skip delta-only or non-mac enclosures.
                if let os = attributes["sparkle:os"], os.lowercased() != "macos" { skipItem = true }
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) { text += String(decoding: CDATABlock, as: UTF8.self) }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard current != nil else { return }
            switch name {
            case "sparkle:shortVersionString": if !t.isEmpty { current?.shortVersion = t }
            case "sparkle:version": if !t.isEmpty { current?.version = t }
            case "title": if current?.title == nil { current?.title = t }
            case "sparkle:channel": if !t.isEmpty { skipItem = true }   // beta channels aren't offered
            case "item":
                if let c = current, !skipItem { items.append(c) }
                current = nil
            default: break
            }
            text = ""
        }
    }
}
