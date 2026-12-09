import Foundation

/// One built-in macOS protection and whether it's on.
public struct ProtectionStatus: Identifiable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case gatekeeper, xprotect, sip, fileVault, firewall }
    public var id: Kind { kind }
    public let kind: Kind
    /// nil when the state couldn't be read.
    public var isOn: Bool?
    public var detail: String

    public var title: String {
        switch kind {
        case .gatekeeper: return "Gatekeeper"
        case .xprotect: return "XProtect"
        case .sip: return "System Integrity Protection"
        case .fileVault: return "FileVault"
        case .firewall: return "Firewall"
        }
    }

    /// What it does, in our own words.
    public var explanation: String {
        switch kind {
        case .gatekeeper: return "Checks that apps you open come from the App Store or a known developer."
        case .xprotect: return "Apple's malware signatures. They update quietly in the background."
        case .sip: return "Stops anything, even with an admin password, from changing core system files."
        case .fileVault: return "Encrypts your disk so a lost or stolen Mac can't be read."
        case .firewall: return "Blocks incoming connections to apps you haven't allowed."
        }
    }

    public var symbol: String {
        switch kind {
        case .gatekeeper: return "checkmark.seal"
        case .xprotect: return "shield.lefthalf.filled"
        case .sip: return "lock.shield"
        case .fileVault: return "lock.doc"
        case .firewall: return "flame"
        }
    }

    /// System Settings anchor to fix it. SIP can only be changed from Recovery.
    public var settingsAnchor: String? {
        switch kind {
        case .gatekeeper: return "com.apple.preference.security?General"
        case .fileVault: return "com.apple.preference.security?FileVault"
        case .firewall: return "com.apple.preference.security?Firewall"
        case .xprotect: return "com.apple.preferences.softwareupdate"
        case .sip: return nil
        }
    }
}

public struct XProtectInfo: Sendable {
    public var version: String?
    public var updated: Date?
    public static let bundle = URL(fileURLWithPath: "/Library/Apple/System/Library/CoreServices/XProtect.bundle")

    public static func read() -> XProtectInfo {
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        let dict = NSDictionary(contentsOf: plist) as? [String: Any]
        let attrs = try? FileManager.default.attributesOfItem(atPath: plist.path)
        return XProtectInfo(version: dict?["CFBundleShortVersionString"] as? String,
                            updated: attrs?[.modificationDate] as? Date)
    }

    /// "XProtect 5377 · updated 3 days ago".
    public var badge: String {
        guard let version else { return "XProtect version unknown" }
        return "XProtect \(version)" + (updated.map { " · updated \(Format.relative($0))" } ?? "")
    }
}

public enum SecurityProbe {
    /// Runs the read-only status commands. Blocking; call off the main thread.
    public static func protections() -> [ProtectionStatus] {
        let gk = ProtectionParsers.gatekeeperOn(Shell.run("/usr/sbin/spctl", ["--status"]).protectionAllText)
        let sip = ProtectionParsers.sipOn(Shell.run("/usr/bin/csrutil", ["status"]).protectionAllText)
        let fv = ProtectionParsers.fileVaultOn(Shell.run("/usr/bin/fdesetup", ["status"]).protectionAllText)
        let fw = ProtectionParsers.firewallOn(Shell.run("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"]).protectionAllText)
        let xp = XProtectInfo.read()
        func word(_ b: Bool?) -> String { b == nil ? "Couldn't check" : (b! ? "On" : "Off") }
        return [
            ProtectionStatus(kind: .gatekeeper, isOn: gk, detail: gk == true ? "Only trusted apps open without a warning" : word(gk)),
            ProtectionStatus(kind: .xprotect, isOn: xp.version != nil, detail: xp.version == nil ? "Not found" :
                                "Version \(xp.version!)" + (xp.updated.map { " · updated \(Format.relative($0))" } ?? "")),
            ProtectionStatus(kind: .sip, isOn: sip, detail: sip == false ? "Can only be turned back on from macOS Recovery" : word(sip)),
            ProtectionStatus(kind: .fileVault, isOn: fv, detail: fv == true ? "Your disk is encrypted" : word(fv)),
            ProtectionStatus(kind: .firewall, isOn: fw, detail: fw == true ? "Incoming connections are filtered" : word(fw)),
        ]
    }
}

extension ShellResult {
    /// stdout + stderr (several tools print status on stderr).
    var protectionAllText: String { output + "\n" + error }
}
