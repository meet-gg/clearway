import Foundation
import Security

/// Who signed a program, read with the Security framework (same data `codesign -dv` prints).
public struct SigningInfo: Hashable, Sendable {
    public enum Status: String, Sendable { case apple, developer, adhoc, unsigned, invalid, missing, unreadable }
    public var status: Status
    public var teamID: String?
    /// Leaf certificate summary, e.g. "Developer ID Application: Example Ltd (ABCDE12345)".
    public var authority: String?

    public init(status: Status, teamID: String? = nil, authority: String? = nil) {
        self.status = status; self.teamID = teamID; self.authority = authority
    }

    /// "Example Ltd" from the Developer ID certificate, else the team id.
    public var developerName: String? {
        if let a = authority, let colon = a.firstIndex(of: ":") {
            var name = a[a.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if let paren = name.range(of: " (", options: .backwards) { name = String(name[..<paren.lowerBound]) }
            if !name.isEmpty { return name }
        }
        return teamID
    }

    /// Plain-language "made by" text for tables.
    public var madeBy: String {
        switch status {
        case .apple: return "Apple"
        case .developer: return developerName ?? "Identified developer"
        case .adhoc, .unsigned: return "Not signed by a developer"
        case .invalid: return "Signature is broken"
        case .missing: return "Program is missing"
        case .unreadable: return "Can't be checked without admin rights"
        }
    }

    public var trusted: Bool { status == .apple || status == .developer }
}

public enum CodeSigning {
    /// Checks a bundle or binary. Resources are not re-hashed so large apps stay fast.
    public static func check(_ url: URL) -> SigningInfo {
        guard FileManager.default.fileExists(atPath: url.path) else { return SigningInfo(status: .missing) }
        guard FileManager.default.isReadableFile(atPath: url.path) else { return SigningInfo(status: .unreadable) }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else {
            return SigningInfo(status: .unsigned)
        }
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources)
        let validity = SecStaticCodeCheckValidity(code, flags, nil)
        if validity == errSecCSUnsigned { return SigningInfo(status: .unsigned) }

        var infoRef: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infoRef)
        let info = (infoRef as? [String: Any]) ?? [:]
        let team = info[kSecCodeInfoTeamIdentifier as String] as? String
        var authority: String?
        if let certs = info[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = certs.first {
            authority = SecCertificateCopySubjectSummary(leaf) as String?
        }
        if validity != errSecSuccess { return SigningInfo(status: .invalid, teamID: team, authority: authority) }
        guard authority != nil else { return SigningInfo(status: .adhoc) }
        let isApple = info[kSecCodeInfoPlatformIdentifier as String] != nil
            || (team == nil && (authority?.hasPrefix("Software Signing") == true || authority?.contains("Apple") == true))
        return SigningInfo(status: isApple ? .apple : .developer, teamID: team, authority: authority)
    }
}
