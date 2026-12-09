import Foundation

public enum Severity: Int, Comparable, Sendable, CaseIterable {
    case none = 0, unusual, suspicious, knownMalware

    public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .none: return "OK"
        case .unusual: return "Unusual"
        case .suspicious: return "Suspicious"
        case .knownMalware: return "Known malware"
        }
    }
}

/// A LaunchAgent or LaunchDaemon plist and what it runs.
public struct LaunchItem: Identifiable, Hashable, Sendable {
    public enum Scope: String, Sendable { case userAgent, systemAgent, systemDaemon }

    public var id: String { plist.path }
    public let plist: URL
    public let label: String
    public let scope: Scope
    public let arguments: [String]
    /// The program file that actually runs, if it can be worked out.
    public let program: String?
    public var signing: SigningInfo
    public var reasons: [String]
    public var severity: Severity
    public var script: MalwareHeuristics.ScriptRun?

    public var isDaemon: Bool { scope == .systemDaemon }
    public var typeLabel: String { isDaemon ? "Launch daemon" : "Launch agent" }
    public var needsAdmin: Bool { scope != .userAgent }

    /// Made-by text, mentioning the interpreter for scripts.
    public var madeBy: String {
        if let s = script { return s.inline ? "Runs inline \(s.interpreter) code" : "Runs a script with \(s.interpreter)" }
        return signing.madeBy
    }

    /// App name from the program path ("…/Foo.app/…" → "Foo"), else the label.
    public var displayName: String {
        if let p = program, let r = p.range(of: ".app/") {
            let before = p[..<r.lowerBound]
            if let slash = before.lastIndex(of: "/") { return String(before[before.index(after: slash)...]) }
        }
        return label
    }

    /// The enclosing .app, if any (for icons).
    public var appURL: URL? {
        guard let p = program, let r = p.range(of: ".app/") else { return nil }
        return URL(fileURLWithPath: String(p[..<r.lowerBound]) + ".app")
    }
}

public enum StartupScanner {
    public static var folders: [(URL, LaunchItem.Scope)] {
        [
            (FileSizer.url("~/Library/LaunchAgents"), .userAgent),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), .systemAgent),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), .systemDaemon),
        ]
    }

    /// Reads every plist in the three standard folders and assesses it. Blocking.
    public static func scan() -> [LaunchItem] {
        var out: [LaunchItem] = []
        for (dir, scope) in folders {
            guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for f in files where f.pathExtension == "plist" {
                if let item = read(f, scope: scope) { out.append(item) }
            }
        }
        return out.sorted { ($0.severity, $1.label) > ($1.severity, $0.label) }
    }

    public static func read(_ plist: URL, scope: LaunchItem.Scope) -> LaunchItem? {
        guard let data = try? Data(contentsOf: plist),
              let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
            return LaunchItem(plist: plist, label: plist.deletingPathExtension().lastPathComponent, scope: scope, arguments: [],
                              program: nil, signing: SigningInfo(status: .missing), reasons: ["The settings file can't be read"],
                              severity: .unusual, script: nil)
        }
        if dict.isEmpty {
            return LaunchItem(plist: plist, label: plist.deletingPathExtension().lastPathComponent, scope: scope, arguments: [],
                              program: nil, signing: SigningInfo(status: .missing), reasons: ["Its settings file is empty, probably left behind by an app"],
                              severity: .unusual, script: nil)
        }
        let label = dict["Label"] as? String ?? plist.deletingPathExtension().lastPathComponent
        let args = dict["ProgramArguments"] as? [String] ?? []
        var program = dict["Program"] as? String ?? args.first
        let bundleOnly = program == nil && dict["BundleProgram"] != nil
        let script = MalwareHeuristics.scriptRun(args.isEmpty ? (program.map { [$0] } ?? []) : args)
        if let s = script, let path = s.script, path.hasPrefix("/") { program = path }
        return assess(plist: plist, label: label, scope: scope, args: args, program: program, script: script, bundleOnly: bundleOnly)
    }

    static func assess(plist: URL, label: String, scope: LaunchItem.Scope, args: [String], program: String?,
                       script: MalwareHeuristics.ScriptRun?, bundleOnly: Bool) -> LaunchItem {
        var reasons: [String] = []
        var severity = Severity.none
        var signing = SigningInfo(status: .missing)

        if let fam = MalwareHeuristics.knownAdware(label) ?? MalwareHeuristics.knownAdware(plist.lastPathComponent)
            ?? program.flatMap(MalwareHeuristics.knownAdware) {
            reasons.append("Matches the \(fam) adware family")
            severity = .knownMalware
        }

        var oddPlace = false
        if let p = program {
            if FileManager.default.fileExists(atPath: p) {
                signing = CodeSigning.check(URL(fileURLWithPath: p))
                if script == nil {
                    switch signing.status {
                    case .unsigned, .adhoc: reasons.append("Not signed by a developer")
                    case .invalid: reasons.append("Its signature doesn't match the program")
                    default: break
                    }
                }
            } else if !bundleOnly {
                reasons.append("The program it points to no longer exists")
            }
            if let odd = MalwareHeuristics.oddLocation(p) { reasons.append(odd); oddPlace = true }
        } else if !bundleOnly {
            reasons.append("Doesn't say which program it runs")
        } else {
            signing = SigningInfo(status: .developer, authority: nil)
        }
        if let s = script {
            reasons.append(s.inline ? "Runs inline \(s.interpreter) code" : "Runs a script with \(s.interpreter)")
        }
        let randomName = MalwareHeuristics.looksRandom(label) || (program.map { MalwareHeuristics.looksRandom(($0 as NSString).lastPathComponent) } ?? false)
        if randomName { reasons.append("Has a random-looking name") }

        if severity < .knownMalware, !reasons.isEmpty {
            let untrusted = !signing.trusted || script != nil
            severity = (untrusted && (oddPlace || randomName)) ? .suspicious : .unusual
        }
        return LaunchItem(plist: plist, label: label, scope: scope, arguments: args, program: program,
                          signing: signing, reasons: reasons, severity: severity, script: script)
    }
}
