import Foundation

public struct SensitiveFile: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let size: Int64
    public let reason: String
    public let isDirectory: Bool
    public init(url: URL, size: Int64, reason: String, isDirectory: Bool = false) {
        self.url = url; self.size = size; self.reason = reason; self.isDirectory = isDirectory
    }
}

/// Finds files whose names suggest personal or financial data.
public enum SensitiveFinder {
    static let words: [String: String] = [
        "bank": "banking", "banking": "banking", "statement": "a statement", "statements": "a statement",
        "tax": "taxes", "taxes": "taxes", "passport": "a passport", "invoice": "an invoice", "invoices": "an invoice",
        "payslip": "a payslip", "payslips": "a payslip", "salary": "salary", "contract": "a contract", "contracts": "a contract",
        "license": "a licence", "licence": "a licence", "ssn": "a social security number", "wallet": "a wallet",
        "recovery": "recovery codes", "seedphrase": "a seed phrase", "privatekey": "a private key", "idcard": "an ID card",
        "passwords": "passwords",
    ]
    static let pairs: [(String, String, String)] = [("seed", "phrase", "a seed phrase"), ("private", "key", "a private key"),
                                                    ("id", "card", "an ID card"), ("driver", "license", "a licence")]
    static let extensions: [String: String] = [
        "pem": "Key or certificate file", "key": "Private key file", "p12": "Certificate with private key",
        "pfx": "Certificate with private key", "kdbx": "Password database", "ovpn": "VPN profile with credentials",
    ]
    /// Common project boilerplate that shouldn't count.
    static let ignoredStems: Set<String> = ["license", "licence", "copying", "license-mit", "license-apache"]

    /// Why a file name looks sensitive, or nil. `.key` needs a PEM check (see `reason(for:)`).
    public static func nameReason(_ name: String) -> String? {
        let ext = (name as NSString).pathExtension.lowercased()
        if let r = extensions[ext] { return r }
        let stem = (name as NSString).deletingPathExtension.lowercased()
        if ignoredStems.contains(stem) { return nil }
        let toks = MalwareHeuristics.tokens(name).map { t -> String in
            let l = t.lowercased()
            let stripped = String(l.reversed().drop(while: \.isNumber).reversed())
            return stripped.isEmpty ? l : stripped
        }
        if toks.count > 1 {
            for i in 0..<(toks.count - 1) {
                for (a, b, r) in pairs where toks[i] == a && toks[i + 1] == b { return "Name mentions \(r)" }
            }
        }
        for t in toks { if let r = words[t] { return "Name mentions \(r)" } }
        return nil
    }

    /// Full check for a file, including the PEM header for `.key` (so Keynote files don't match).
    public static func reason(for url: URL) -> String? {
        guard let r = nameReason(url.lastPathComponent) else { return nil }
        if url.pathExtension.lowercased() == "key" {
            guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? fh.close() }
            let head = (try? fh.read(upToCount: 64)) ?? Data()
            return String(decoding: head, as: UTF8.self).contains("-----BEGIN") ? r : nil
        }
        return r
    }

    public static var roots: [URL] { ["~/Downloads", "~/Desktop", "~/Documents"].map(FileSizer.url) }

    /// Depth 3, files under 500 MB, skipping hidden items, packages, code repos and node_modules. Blocking, read-only.
    public static func find(roots: [URL] = SensitiveFinder.roots, maxDepth: Int = 3, maxSize: Int64 = 500_000_000) -> [SensitiveFile] {
        var out: [SensitiveFile] = []
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .fileSizeKey, .isRegularFileKey]
        for root in roots {
            guard let e = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                        errorHandler: { _, _ in true }) else { continue }
            for case let u as URL in e {
                guard let v = try? u.resourceValues(forKeys: Set(keys)) else { continue }
                if v.isSymbolicLink == true { continue }
                if v.isDirectory == true {
                    if v.isPackage == true || u.lastPathComponent == "node_modules" || e.level >= maxDepth
                        || fm.fileExists(atPath: u.appendingPathComponent(".git").path) { e.skipDescendants() }
                    continue
                }
                guard v.isRegularFile == true else { continue }
                let size = Int64(v.fileSize ?? 0)
                guard size < maxSize, let r = reason(for: u) else { continue }
                out.append(SensitiveFile(url: u, size: size, reason: r))
            }
        }
        return out.sorted { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }
    }
}
