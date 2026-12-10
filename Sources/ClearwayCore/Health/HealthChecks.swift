import Foundation

/// Self-checks for the Mac health group's pure logic. Returns failure descriptions (empty = all good).
public enum HealthChecks {
    public static func run() -> [String] {
        var f: [String] = []
        func expect(_ cond: Bool, _ msg: String) { if !cond { f.append("Health: " + msg) } }

        // Version compare
        let cases: [(String, String, ComparisonResult)] = [
            ("1.2.10", "1.2.9", .orderedDescending),
            ("1.2", "1.2.0", .orderedSame),
            ("2.0", "10.0", .orderedAscending),
            ("v3.1", "3.0.9", .orderedDescending),
            ("5.0 (1234)", "5.0", .orderedSame),
            ("1.0b3", "1.0", .orderedAscending),
            ("2024.3", "2024.10", .orderedAscending),
            ("120.0.6099.71", "120.0.6099.109", .orderedAscending),
        ]
        for (a, b, want) in cases {
            let got = Versions.compare(a, b)
            expect(got == want, "compare(\(a), \(b)) = \(got.rawValue), want \(want.rawValue)")
        }
        expect(Versions.leadingNumeric("1.2.3,456:abc") == "1.2.3", "leadingNumeric of cask version")
        expect(!Versions.isComparable("latest"), "'latest' should not be comparable")

        // Appcast
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item><title>1.4</title>
              <enclosure url="https://example.com/a-1.4.zip" sparkle:version="140" sparkle:shortVersionString="1.4" length="1" type="application/octet-stream"/>
            </item>
            <item><title>1.10</title><sparkle:version>1100</sparkle:version><sparkle:shortVersionString>1.10</sparkle:shortVersionString>
              <enclosure url="https://example.com/a-1.10.zip" length="1" type="application/octet-stream"/>
            </item>
            <item><title>2.0 beta</title><sparkle:channel>beta</sparkle:channel>
              <enclosure url="https://example.com/a-2.0b.zip" sparkle:version="2000" sparkle:shortVersionString="2.0"/>
            </item>
          </channel>
        </rss>
        """
        let rel = Appcast.newest(in: xml)
        expect(rel?.shortVersion == "1.10", "appcast newest short version = \(rel?.shortVersion ?? "nil"), want 1.10")
        expect(rel?.version == "1100", "appcast newest build")
        expect(rel?.downloadURL?.absoluteString == "https://example.com/a-1.10.zip", "appcast download URL")

        // Chrome __MSG_ resolution
        let messages: [String: Any] = ["appName": ["message": "Tab Saver"], "appDesc": ["message": "Saves tabs"]]
        expect(ChromeManifest.resolve("__MSG_appName__", messages: messages) == "Tab Saver", "__MSG_appName__ resolution")
        expect(ChromeManifest.resolve("__MSG_APPNAME__", messages: messages) == "Tab Saver", "__MSG_ case-insensitive")
        expect(ChromeManifest.resolve("Plain", messages: messages) == "Plain", "plain names untouched")
        expect(ChromeManifest.resolve("__MSG_missing__", messages: messages) == "__MSG_missing__", "missing key kept")

        // BTM parsing
        let btm = """
         Records for UID 501 : 8A0F
         Items:

         #1:
                         UUID: 1
                         Name: Helper
                         Type: login item (0x4)
                  Disposition: [enabled, allowed, notified] (0xb)
                   Identifier: 4.com.x.helper
            Parent Identifier: 2.com.x.app

         #2:
                         Name: com.x.agent
                         Type: legacy agent (0x10008)
                  Disposition: [disabled, allowed, notified] (0xa)
                   Identifier: 8.com.x.agent
                          URL: file:///Library/LaunchAgents/com.x.agent.plist
          Embedded Item Identifiers:
            #1: 16.com.x.y
        """
        let items = BTMParser.parse(btm)
        expect(items.count == 2, "BTM parsed \(items.count) items, want 2")
        expect(items.first?.isLoginItem == true && items.first?.enabled == true, "BTM login item")
        expect(items.last?.isBackgroundItem == true && items.last?.enabled == false, "BTM background item disabled")

        // pluginkit parsing
        let pk = """
             com.example.safari.Extension(4.1.0)
        \t            Path = /Applications/Example.app/Contents/PlugIns/Ext.appex
        \t             SDK = com.apple.Safari.web-extension
        \t   Parent Bundle = /Applications/Example.app
        \t    Display Name = Example Extension

         (1 plug-in)
        """
        let recs = PluginKitParser.parse(pk)
        expect(recs.count == 1 && recs.first?.version == "4.1.0" && recs.first?.displayName == "Example Extension", "pluginkit parse")

        // Memory math
        let m = MemoryBreakdown.from(pageSize: 16384, total: 16384 * 1000, internalPages: 400, purgeablePages: 50, externalPages: 100,
                                     wiredPages: 150, compressorPages: 50, freePages: 300)
        expect(m.app == 350 * 16384 && m.cached == 150 * 16384 && m.used == 550 * 16384, "memory breakdown math")

        // Cask index
        let cask = #"[{"token":"foo","version":"1.2.3,99","artifacts":[{"app":["Foo.app"]},{"zap":[]}]},{"token":"bar","version":"2.0","artifacts":[{"app":[{"target":"Bar Pro.app"}]}]}]"#
        let idx = UpdateChecker.caskIndex(from: Data(cask.utf8))
        expect(idx["foo.app"] == "1.2.3,99" && idx["bar pro.app"] == "2.0", "cask index")

        // Cask catalogue: bundle-id matching and download/homepage details
        let cask2 = #"[{"token":"zed","version":"0.200.1","homepage":"https://zed.dev","url":"https://zed.dev/dl.dmg","artifacts":[{"app":["Zed.app"]},{"zap":[{"quit":"dev.zed.Zed"}]}]}]"#
        let cat = UpdateChecker.caskCatalogue(from: Data(cask2.utf8))
        expect(cat["id:dev.zed.zed"]?.token == "zed" && cat["zed.app"]?.download?.host == "zed.dev", "cask catalogue by bundle id")

        // electron-updater feeds
        expect(UpdateChecker.electronFeedURL(yaml: "owner: acme\nrepo: 'tool'\nprovider: github\n")?.absoluteString
               == "https://github.com/acme/tool/releases/latest/download/latest-mac.yml", "electron github feed")
        expect(UpdateChecker.electronFeedURL(yaml: "provider: generic\nurl: https://dl.example.com/app\nchannel: beta\n")?.absoluteString
               == "https://dl.example.com/app/beta-mac.yml", "electron generic feed")
        expect(UpdateChecker.electronFeedURL(yaml: "provider: s3\nbucket: x\n") == nil, "electron unsupported provider")
        expect(UpdateChecker.electronVersion(yaml: "version: 3.4.5\nfiles:\n  - url: a.zip\n") == "3.4.5", "electron version")

        // Clearway self-update
        let relJSON = #"{"tag_name":"v0.2.0","name":"Clearway 0.2.0","body":"New stuff","html_url":"https://github.com/meet-gg/clearway/releases/tag/v0.2.0","draft":false,"prerelease":false,"assets":[{"name":"Clearway.dmg","browser_download_url":"https://x/Clearway.dmg"},{"name":"Clearway.zip","size":5000000,"browser_download_url":"https://x/Clearway.zip"}]}"#
        let r = SelfUpdate.parseRelease(Data(relJSON.utf8))
        expect(r?.version == "0.2.0" && r?.download.lastPathComponent == "Clearway.zip" && r?.size == 5_000_000, "release parsing")
        expect(SelfUpdate.parseRelease(Data(relJSON.replacingOccurrences(of: #""prerelease":false"#, with: #""prerelease":true"#).utf8)) == nil, "pre-release ignored")
        if let r {
            expect(SelfUpdate.isNewer(r, than: "0.1.2") && !SelfUpdate.isNewer(r, than: "0.2.0") && !SelfUpdate.isNewer(r, than: nil), "release newer")
        }
        let translocated = URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/ABC/d/Clearway.app")
        expect(SelfUpdate.installTarget(running: translocated, original: { _ in URL(fileURLWithPath: "/Users/a/Downloads/Clearway.app") }).path
               == "/Users/a/Downloads/Clearway.app", "translocated app updates its original, not a new copy")
        expect(SelfUpdate.installTarget(running: translocated, original: { _ in nil }).path
               == "/Applications/Clearway.app", "translocated fallback")
        expect(SelfUpdate.installTarget(running: URL(fileURLWithPath: "/Users/a/Applications/Clearway.app")).path
               == "/Users/a/Applications/Clearway.app", "in-place install target")
        let script = SelfUpdate.installScript(pid: 42, newApp: URL(fileURLWithPath: "/tmp/u/x/Clearway.app"), target: URL(fileURLWithPath: "/Applications/Clearway.app"))
        expect(script.contains("kill -0 42") && script.contains("'/Applications/Clearway.app'") && script.contains("mv \"$OLD\" \"$TARGET\""), "install script")
        expect(script.contains("kill 42"), "installer ends an app that didn't quit before swapping")
        expect(SelfUpdate.notesForDisplay("## Clearway 1.0\n\nIntro\n- **A:** one") == "Intro\n• **A:** one", "update notes drop headings, show bullets")

        return f
    }
}
