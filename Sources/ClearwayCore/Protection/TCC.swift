import Foundation
import SQLite3

/// A privacy category shown in App Permissions.
public struct PermissionCategory: Identifiable, Hashable, Sendable {
    public var id: String { key }
    public let key: String
    public let title: String
    public let symbol: String
    /// TCC service names that belong here (empty when macOS keeps the list elsewhere, e.g. Location).
    public let services: [String]
    /// Anchor for `x-apple.systempreferences:com.apple.preference.security?<anchor>`.
    public let anchor: String
    public let explanation: String

    public var settingsPath: String { "com.apple.preference.security?" + anchor }

    public static let all: [PermissionCategory] = [
        .init(key: "camera", title: "Camera", symbol: "camera", services: ["kTCCServiceCamera"], anchor: "Privacy_Camera",
              explanation: "Can turn on your camera."),
        .init(key: "microphone", title: "Microphone", symbol: "mic", services: ["kTCCServiceMicrophone"], anchor: "Privacy_Microphone",
              explanation: "Can listen through your microphone."),
        .init(key: "screen", title: "Screen Recording", symbol: "rectangle.dashed.badge.record", services: ["kTCCServiceScreenCapture"], anchor: "Privacy_ScreenCapture",
              explanation: "Can see everything on your screen, including other apps' windows."),
        .init(key: "fda", title: "Full Disk Access", symbol: "internaldrive", services: ["kTCCServiceSystemPolicyAllFiles"], anchor: "Privacy_AllFiles",
              explanation: "Can read Mail, Messages, Safari data and other protected files."),
        .init(key: "accessibility", title: "Accessibility", symbol: "accessibility", services: ["kTCCServiceAccessibility"], anchor: "Privacy_Accessibility",
              explanation: "Can control your Mac: click, type and read what's in other apps."),
        .init(key: "input", title: "Input Monitoring", symbol: "keyboard", services: ["kTCCServiceListenEvent", "kTCCServicePostEvent"], anchor: "Privacy_ListenEvent",
              explanation: "Can see keys you press and mouse movement, even in other apps."),
        .init(key: "automation", title: "Automation", symbol: "gearshape.2", services: ["kTCCServiceAppleEvents"], anchor: "Privacy_Automation",
              explanation: "Can send commands to other apps, like Finder or Mail."),
        .init(key: "location", title: "Location", symbol: "location", services: [], anchor: "Privacy_LocationServices",
              explanation: "Can see where your Mac is. macOS keeps this list private, so check it in System Settings."),
        .init(key: "contacts", title: "Contacts", symbol: "person.crop.circle", services: ["kTCCServiceAddressBook"], anchor: "Privacy_Contacts",
              explanation: "Can read your address book."),
        .init(key: "photos", title: "Photos", symbol: "photo.on.rectangle", services: ["kTCCServicePhotos", "kTCCServicePhotosAdd"], anchor: "Privacy_Photos",
              explanation: "Can see or add to your photo library."),
    ]

    /// Name `tccutil` expects ("kTCCServiceCamera" → "Camera").
    public static func tccutilName(_ service: String) -> String {
        service.hasPrefix("kTCCService") ? String(service.dropFirst("kTCCService".count)) : service
    }
}

/// One row of the TCC database.
public struct TCCGrant: Identifiable, Hashable, Sendable {
    public var id: String { "\(systemDB ? "s" : "u")|\(service)|\(client)|\(target ?? "")" }
    public let service: String
    /// Bundle id, or an absolute path when `clientIsPath`.
    public let client: String
    public let clientIsPath: Bool
    /// 0 denied, 2 allowed, 3 limited.
    public let authValue: Int
    /// Automation target bundle id.
    public let target: String?
    /// True for /Library (system-wide) grants, which only System Settings can change.
    public let systemDB: Bool

    public var allowed: Bool { authValue == 2 || authValue == 3 }
}

public enum TCCReader {
    public static var userDB: URL { FileSizer.url("~/Library/Application Support/com.apple.TCC/TCC.db") }
    public static let systemDB = URL(fileURLWithPath: "/Library/Application Support/com.apple.TCC/TCC.db")

    /// Reads one database read-only. nil if it can't be opened (no Full Disk Access).
    public static func read(_ url: URL, system: Bool) -> [TCCGrant]? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            sqlite3_close(db); return nil
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let sql = "SELECT service, client, client_type, auth_value, indirect_object_identifier FROM access"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        var out: [TCCGrant] = []
        func text(_ i: Int32) -> String? { sqlite3_column_text(stmt, i).map { String(cString: $0) } }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let service = text(0), let client = text(1) else { continue }
            let target = text(4).flatMap { $0 == "UNUSED" || $0.isEmpty ? nil : $0 }
            out.append(TCCGrant(service: service, client: client, clientIsPath: sqlite3_column_int(stmt, 2) == 1,
                                authValue: Int(sqlite3_column_int(stmt, 3)), target: target, systemDB: system))
        }
        return out
    }

    /// User and (if readable) system grants. `readable` is false without Full Disk Access.
    public static func readAll() -> (grants: [TCCGrant], readable: Bool) {
        guard let user = read(userDB, system: false) else { return ([], false) }
        return (user + (read(systemDB, system: true) ?? []), true)
    }

    /// Resets one of the user's own grants. macOS will ask the app again next time.
    public static func reset(service: String, bundleID: String) async -> ShellResult {
        await Shell.runAsync("/usr/bin/tccutil", ["reset", PermissionCategory.tccutilName(service), bundleID])
    }
}
