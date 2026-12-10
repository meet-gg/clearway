import Foundation

/// A published Clearway release on GitHub.
public struct ClearwayRelease: Sendable, Equatable {
    public var version: String
    public var title: String
    public var notes: String
    public var page: URL
    public var download: URL
    public var size: Int64?
    public var published: Date?
}

/// Clearway's own updater: finds the latest GitHub release, downloads it, swaps the app in place and relaunches.
public enum SelfUpdate {
    public static let repo = "meet-gg/clearway"
    public static let bundleID = "dev.clearway.mac"
    static let assetName = "Clearway.zip"

    /// The running app's version. Nil when running outside an app bundle (e.g. `swift run`).
    public static var currentVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.httpAdditionalHeaders = ["User-Agent": "Clearway-Updater"]
        return URLSession(configuration: c)
    }()

    // MARK: Finding the latest release

    /// Parses the GitHub "latest release" JSON. Ignores drafts, pre-releases and releases without the app zip.
    public static func parseRelease(_ data: Data) -> ClearwayRelease? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (j["draft"] as? Bool) != true, (j["prerelease"] as? Bool) != true,
              let tag = j["tag_name"] as? String, Versions.isComparable(tag),
              let page = (j["html_url"] as? String).flatMap(URL.init(string:)) else { return nil }
        let assets = (j["assets"] as? [[String: Any]]) ?? []
        let zip = assets.first { ($0["name"] as? String) == assetName }
            ?? assets.first { ($0["name"] as? String)?.hasSuffix(".zip") == true }
        guard let z = zip, let dl = (z["browser_download_url"] as? String).flatMap(URL.init(string:)) else { return nil }
        let date = (j["published_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        return ClearwayRelease(version: Versions.leadingNumeric(tag), title: (j["name"] as? String) ?? tag,
                               notes: (j["body"] as? String) ?? "", page: page, download: dl,
                               size: (z["size"] as? NSNumber)?.int64Value, published: date)
    }

    /// The newest release. Uses the GitHub API (release notes included); if that's unavailable
    /// (offline API, rate limit), falls back to following the /releases/latest redirect.
    public static func latest() async -> ClearwayRelease? {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let (d, r) = try? await session.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200,
           let rel = parseRelease(d) { return rel }

        // Fallback: github.com/<repo>/releases/latest redirects to …/releases/tag/vX.Y.Z
        var head = URLRequest(url: URL(string: "https://github.com/\(repo)/releases/latest")!)
        head.httpMethod = "HEAD"
        guard let (_, r) = try? await session.data(for: head), let final = r.url,
              final.path.contains("/releases/tag/") else { return nil }
        let tag = final.lastPathComponent
        guard Versions.isComparable(tag) else { return nil }
        return ClearwayRelease(version: Versions.leadingNumeric(tag), title: "Clearway \(tag)", notes: "",
                               page: final, download: URL(string: "https://github.com/\(repo)/releases/download/\(tag)/\(assetName)")!,
                               size: nil, published: nil)
    }

    public static func isNewer(_ release: ClearwayRelease, than current: String?) -> Bool {
        guard let current else { return false }
        return Versions.isNewer(release.version, than: current)
    }

    // MARK: Downloading and checking

    public enum UpdateError: LocalizedError {
        case download(String), invalid(String), install(String)
        public var errorDescription: String? {
            switch self {
            case .download(let s): return "Download failed: \(s)"
            case .invalid(let s): return "The downloaded update isn't valid: \(s)"
            case .install(let s): return "Couldn't install the update: \(s)"
            }
        }
    }

    /// Downloads the release zip, reporting progress from 0 to 1. Returns the zip's location.
    public static func download(_ release: ClearwayRelease, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ClearwayUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let zip = dir.appendingPathComponent(assetName)

        let (bytes, resp) = try await session.bytes(from: release.download)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw UpdateError.download("server answered \((resp as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        let expected = max(http.expectedContentLength, release.size ?? 0)
        FileManager.default.createFile(atPath: zip.path, contents: nil)
        let out = try FileHandle(forWritingTo: zip)
        defer { try? out.close() }
        var buffer = Data(); buffer.reserveCapacity(1 << 16)
        var written: Int64 = 0
        var lastReported = -1.0
        for try await b in bytes {
            buffer.append(b)
            if buffer.count >= 1 << 16 {
                try out.write(contentsOf: buffer); written += Int64(buffer.count); buffer.removeAll(keepingCapacity: true)
                if expected > 0 {
                    let p = min(1, Double(written) / Double(expected))
                    if p - lastReported >= 0.01 { lastReported = p; progress(p) }
                }
            }
        }
        if !buffer.isEmpty { try out.write(contentsOf: buffer); written += Int64(buffer.count) }
        guard written > 100_000 else { throw UpdateError.download("the file is too small (\(written) bytes)") }
        progress(1)
        return zip
    }

    /// Unzips and checks the update: it must be Clearway, and newer than what's running.
    public static func prepare(zip: URL, expectedNewerThan current: String?) throws -> URL {
        let out = zip.deletingLastPathComponent().appendingPathComponent("x", isDirectory: true)
        let r = Shell.run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path], timeout: 120)
        guard r.status == 0 else { throw UpdateError.invalid("couldn't unzip it") }
        let app = out.appendingPathComponent("Clearway.app")
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any] else {
            throw UpdateError.invalid("no Clearway.app inside")
        }
        guard info["CFBundleIdentifier"] as? String == bundleID else { throw UpdateError.invalid("it isn't Clearway") }
        guard let exe = info["CFBundleExecutable"] as? String,
              FileManager.default.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/\(exe)").path) else {
            throw UpdateError.invalid("the app is incomplete")
        }
        if let current, let v = info["CFBundleShortVersionString"] as? String, !Versions.isNewer(v, than: current) {
            throw UpdateError.invalid("version \(v) isn't newer than \(current)")
        }
        return app
    }

    // MARK: Installing

    /// Where the update goes: always the existing app, replaced in place (never a second copy).
    /// - Normal case: the running bundle's own path.
    /// - Opened from Downloads, so macOS runs it from a hidden "translocated" copy: the original bundle.
    /// - Running from the disk image: the copy in /Applications (the place it is meant to live).
    public static func installTarget(running: URL = Bundle.main.bundleURL,
                                     original: (URL) -> URL? = originalPath(ofTranslocated:)) -> URL {
        let p = running.path
        if p.contains("/AppTranslocation/") {
            return original(running) ?? URL(fileURLWithPath: "/Applications/Clearway.app")
        }
        if p.hasPrefix("/Volumes/") || p.hasPrefix(FileManager.default.temporaryDirectory.path) {
            return URL(fileURLWithPath: "/Applications/Clearway.app")
        }
        return running
    }

    /// Asks macOS where a translocated app really lives (Security framework's SecTranslocate API).
    public static func originalPath(ofTranslocated url: URL) -> URL? {
        guard let h = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let sym = dlsym(h, "SecTranslocateCreateOriginalPathForURL") else { return nil }
        typealias Fn = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        let fn = unsafeBitCast(sym, to: Fn.self)
        guard let orig = fn(url as CFURL, nil)?.takeRetainedValue() as URL?, orig.path != url.path,
              FileManager.default.fileExists(atPath: orig.path) else { return nil }
        return orig
    }

    public static func canInstall(to target: URL) -> Bool {
        let fm = FileManager.default
        let parent = target.deletingLastPathComponent().path
        return fm.isWritableFile(atPath: parent) && (!fm.fileExists(atPath: target.path) || fm.isWritableFile(atPath: target.path))
    }

    /// The shell script that swaps the app once Clearway has quit, then relaunches it. Rolls back on failure.
    public static func installScript(pid: Int32, newApp: URL, target: URL) -> String {
        let q = Shell.quote
        return """
        #!/bin/bash
        NEW=\(q(newApp.path)); TARGET=\(q(target.path)); OLD="$TARGET.clearway-old"
        for _ in $(seq 1 100); do kill -0 \(pid) 2>/dev/null || break; sleep 0.1; done
        # Never swap under a running app: if it didn't quit, end it (it asked to be updated).
        if kill -0 \(pid) 2>/dev/null; then kill \(pid) 2>/dev/null; sleep 1; kill -9 \(pid) 2>/dev/null; sleep 0.3; fi
        rm -rf "$OLD"
        if [ -e "$TARGET" ]; then mv "$TARGET" "$OLD" || { open "$TARGET"; exit 1; }; fi
        if ! mv "$NEW" "$TARGET"; then
          [ -e "$OLD" ] && mv "$OLD" "$TARGET"; open "$TARGET"; exit 1
        fi
        xattr -cr "$TARGET" 2>/dev/null
        codesign --verify --deep --strict "$TARGET" 2>/dev/null || codesign --force --deep --sign - "$TARGET" >/dev/null 2>&1
        rm -rf "$OLD"
        open "$TARGET"
        rm -rf "$(dirname "$(dirname "$NEW")")"
        """
    }

    /// Release notes as shown in the update window: no "#" heading lines, "- " bullets as "•".
    public static func notesForDisplay(_ notes: String) -> String {
        notes.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
            .map { $0.hasPrefix("- ") ? "• " + $0.dropFirst(2) : $0 }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Starts the installer script in the background. The caller must quit the app right after.
    public static func launchInstaller(newApp: URL, target: URL) throws {
        let script = newApp.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("install.sh")
        try installScript(pid: ProcessInfo.processInfo.processIdentifier, newApp: newApp, target: target)
            .write(to: script, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { throw UpdateError.install(error.localizedDescription) }
    }
}
