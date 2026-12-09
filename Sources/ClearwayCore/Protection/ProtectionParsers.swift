import Foundation

/// Pure parsers for the output of the macOS command-line tools the Protection tools use.
/// Kept free of side effects so `ProtectionChecks` can feed them sample text.
public enum ProtectionParsers {
    /// `spctl --status` → "assessments enabled" / "assessments disabled".
    public static func gatekeeperOn(_ output: String) -> Bool? {
        let s = output.lowercased()
        if s.contains("assessments enabled") { return true }
        if s.contains("assessments disabled") { return false }
        return nil
    }

    /// `csrutil status` → "System Integrity Protection status: enabled." (may add "(Custom Configuration)").
    public static func sipOn(_ output: String) -> Bool? {
        let s = output.lowercased()
        guard let r = s.range(of: "status:") else { return nil }
        let rest = s[r.upperBound...].trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("enabled") { return true }
        if rest.hasPrefix("disabled") { return false }
        return nil
    }

    /// `fdesetup status` → "FileVault is On." / "FileVault is Off." / "Encryption in progress…".
    public static func fileVaultOn(_ output: String) -> Bool? {
        let s = output.lowercased()
        if s.contains("filevault is on") { return true }
        if s.contains("filevault is off") { return false }
        if s.contains("encryption in progress") { return true }
        if s.contains("decryption in progress") { return false }
        return nil
    }

    /// `socketfilterfw --getglobalstate` → "Firewall is enabled. (State = 1)" / "Firewall is disabled. (State = 0)".
    public static func firewallOn(_ output: String) -> Bool? {
        let s = output.lowercased()
        if let r = s.range(of: "state = ") {
            let digit = s[r.upperBound...].prefix(1)
            if let n = Int(digit) { return n > 0 }
        }
        if s.contains("is enabled") { return true }
        if s.contains("is disabled") { return false }
        return nil
    }

    public struct CodesignInfo: Equatable, Sendable {
        public var authorities: [String] = []
        public var teamID: String?
        public var identifier: String?
        public var adhoc = false
        public var unsigned = false
    }

    /// `codesign -dv --verbose=2 <path>` (stderr) → authorities, team, identifier.
    public static func codesign(_ output: String) -> CodesignInfo {
        var info = CodesignInfo()
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.contains("code object is not signed") { info.unsigned = true }
            if line.hasPrefix("Authority=") { info.authorities.append(String(line.dropFirst("Authority=".count))) }
            if line.hasPrefix("TeamIdentifier=") {
                let t = String(line.dropFirst("TeamIdentifier=".count))
                info.teamID = t == "not set" ? nil : t
            }
            if line.hasPrefix("Identifier=") { info.identifier = String(line.dropFirst("Identifier=".count)) }
            if line.hasPrefix("Signature=adhoc") || line.contains("flags=0x2(adhoc)") { info.adhoc = true }
        }
        return info
    }

    /// `networksetup -listallhardwareports` → the device of the Wi-Fi (or AirPort) port, e.g. "en0".
    public static func wifiDevice(_ output: String) -> String? {
        var lastPort: String?
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Hardware Port:") {
                lastPort = line.dropFirst("Hardware Port:".count).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("Device:"), let p = lastPort, p == "Wi-Fi" || p == "AirPort" {
                let d = line.dropFirst("Device:".count).trimmingCharacters(in: .whitespaces)
                return d.isEmpty ? nil : d
            }
        }
        return nil
    }

    /// `networksetup -listpreferredwirelessnetworks en0` → SSIDs (one per tab-indented line).
    public static func preferredNetworks(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = String(raw)
            guard line.hasPrefix("\t") || line.hasPrefix(" ") else { return nil }
            let ssid = line.trimmingCharacters(in: .whitespaces)
            return ssid.isEmpty ? nil : ssid
        }
    }

    /// `networksetup -getairportnetwork en0` → "Current Wi-Fi Network: Name" (nil when not associated).
    public static func currentNetwork(_ output: String) -> String? {
        guard let r = output.range(of: "Network: ") else { return nil }
        let name = output[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// `profiles list` → profile identifiers. Screen Time's managed-settings profiles are left out.
    public static func profileIdentifiers(_ output: String) -> [String] {
        var ids: [String] = []
        for raw in output.split(whereSeparator: \.isNewline) {
            guard let r = raw.range(of: "profileIdentifier:") else { continue }
            let id = raw[r.upperBound...].trimmingCharacters(in: .whitespaces)
            if id.isEmpty || id.hasPrefix("com.apple.ManagedSettings") { continue }
            if !ids.contains(id) { ids.append(id) }
        }
        return ids
    }
}
