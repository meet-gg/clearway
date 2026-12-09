import Foundation

/// Self-checks for the Protection tools' pure logic. Returns failure messages (empty = all good).
/// The only thing it writes or deletes is a temporary folder it creates itself.
public enum ProtectionChecks {
    public static func run() -> [String] {
        var f: [String] = []
        func expect(_ ok: Bool, _ msg: String) { if !ok { f.append("Protection: " + msg) } }

        // Random-looking names
        for s in ["com.qxzvbnmtrk.agent", "a8f3k2l9x0q7", "zxcvbnmlkj", "com.wdkfjhgtr.plist"] {
            expect(MalwareHeuristics.looksRandom(s), "should look random: \(s)")
        }
        for s in ["com.google.keystone.agent", "com.apple.mDNSResponder", "com.docker.vmnetd", "GoogleUpdater",
                  "com.microsoft.update.agent", "org.pqrs.karabiner", "homebrew.mxcl.postgresql",
                  "com.example.sync-dashboard", "com.example.worklog-menubar", "com.google.GoogleUpdater.wake"] {
            expect(!MalwareHeuristics.looksRandom(s), "shouldn't look random: \(s)")
        }
        expect(MalwareHeuristics.tokens("com.apple.mDNSResponder") == ["com", "apple", "m", "DNS", "Responder"], "camel-case split")

        // Interpreters and locations
        expect(MalwareHeuristics.scriptRun(["/usr/bin/python3", "/Users/x/.hidden/run.py"]) ==
               .init(interpreter: "python3", script: "/Users/x/.hidden/run.py", inline: false), "python3 script")
        expect(MalwareHeuristics.scriptRun(["/usr/bin/env", "python3.11", "x.py"])?.interpreter == "python3.11", "env python3.11")
        expect(MalwareHeuristics.scriptRun(["/bin/sh", "-c", "echo hi"])?.inline == true, "sh -c inline")
        expect(MalwareHeuristics.scriptRun(["/usr/bin/osascript", "-e", "beep"])?.inline == true, "osascript -e")
        expect(MalwareHeuristics.scriptRun(["/Applications/Foo.app/Contents/MacOS/Foo"]) == nil, "app isn't a script")
        expect(MalwareHeuristics.scriptRun(["/usr/local/bin/shellcheck"]) == nil, "shellcheck isn't sh")
        expect(MalwareHeuristics.oddLocation("/Users/x/.local/bin/agent") != nil, "hidden folder")
        expect(MalwareHeuristics.oddLocation("/private/tmp/a") != nil, "temp folder")
        expect(MalwareHeuristics.oddLocation("/Applications/Foo.app/Contents/MacOS/Foo") == nil, "app path is fine")

        // Adware names
        expect(MalwareHeuristics.knownAdware("com.pcv.hlpramc") == "Adload", "com.pcv. prefix")
        expect(MalwareHeuristics.knownAdware("MacKeeper Helper") != nil, "MacKeeper name")
        expect(MalwareHeuristics.knownAdware("Advanced Mac Cleaner.app") != nil, "phrase")
        expect(MalwareHeuristics.knownAdware("com.google.Chrome") == nil, "Chrome isn't adware")
        expect(MalwareHeuristics.knownAdware("SpigotMC server") == nil, "Spigot (Minecraft) isn't flagged by name")

        // Parsers
        expect(ProtectionParsers.gatekeeperOn("assessments enabled\n") == true, "spctl on")
        expect(ProtectionParsers.gatekeeperOn("assessments disabled") == false, "spctl off")
        expect(ProtectionParsers.sipOn("System Integrity Protection status: enabled.") == true, "csrutil on")
        expect(ProtectionParsers.sipOn("System Integrity Protection status: disabled.") == false, "csrutil off")
        expect(ProtectionParsers.fileVaultOn("FileVault is On.") == true, "fdesetup on")
        expect(ProtectionParsers.fileVaultOn("FileVault is Off.") == false, "fdesetup off")
        expect(ProtectionParsers.firewallOn("Firewall is enabled. (State = 1)") == true, "firewall on")
        expect(ProtectionParsers.firewallOn("Firewall is disabled. (State = 0)") == false, "firewall off")
        expect(ProtectionParsers.firewallOn("Firewall is blocking all non-essential incoming connections. (State = 2)") == true, "firewall block-all")
        let cs = ProtectionParsers.codesign("""
        Executable=/Applications/Foo.app/Contents/MacOS/Foo
        Identifier=com.example.foo
        Authority=Developer ID Application: Example Ltd (ABCDE12345)
        Authority=Developer ID Certification Authority
        Authority=Apple Root CA
        TeamIdentifier=ABCDE12345
        """)
        expect(cs.teamID == "ABCDE12345" && cs.authorities.count == 3 && cs.identifier == "com.example.foo", "codesign parse")
        expect(ProtectionParsers.codesign("/tmp/x: code object is not signed at all").unsigned, "codesign unsigned")
        expect(SigningInfo(status: .developer, teamID: "ABCDE12345", authority: "Developer ID Application: Example Ltd (ABCDE12345)").developerName == "Example Ltd", "developer name")
        let ports = "Hardware Port: Ethernet\nDevice: en1\nEthernet Address: x\n\nHardware Port: Wi-Fi\nDevice: en0\nEthernet Address: y\n"
        expect(ProtectionParsers.wifiDevice(ports) == "en0", "wifi device")
        expect(ProtectionParsers.preferredNetworks("Preferred networks on en0:\n\tHome Net\n\tCafe\n") == ["Home Net", "Cafe"], "preferred networks")
        expect(ProtectionParsers.currentNetwork("Current Wi-Fi Network: Home Net\n") == "Home Net", "current network")
        expect(ProtectionParsers.currentNetwork("You are not associated with an AirPort network.") == nil, "no current network")
        expect(ProtectionParsers.profileIdentifiers("""
        user[1] attribute: profileIdentifier: com.apple.ManagedSettings.macOS.ABC
        user[2] attribute: profileIdentifier: com.example.vpn
        There are 2 user configuration profiles installed for 'user'
        """) == ["com.example.vpn"], "profiles parse")

        // Sensitive names
        expect(SensitiveFinder.nameReason("Bank Statement March.pdf") != nil, "bank statement")
        expect(SensitiveFinder.nameReason("tax2023.pdf") != nil, "tax2023")
        expect(SensitiveFinder.nameReason("syntax-notes.txt") == nil, "syntax isn't tax")
        expect(SensitiveFinder.nameReason("my seed phrase.txt") != nil, "seed phrase")
        expect(SensitiveFinder.nameReason("LICENSE") == nil, "LICENSE ignored")
        expect(SensitiveFinder.nameReason("server.pem") != nil, "pem")
        expect(SensitiveFinder.nameReason("holiday.jpg") == nil, "holiday photo")

        // Refusals (pure checks only; nothing real is passed to the shredder)
        expect(Shredder.refusal(for: FileSizer.home) != nil, "home folder refused")
        expect(Shredder.refusal(for: URL(fileURLWithPath: "/System/Library")) != nil, "/System refused")
        expect(Shredder.refusal(for: FileSizer.url("~/Documents")) != nil, "Documents folder itself refused")

        // Shredding a temp folder we create ourselves
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("clearway-shred-check-\(UUID().uuidString)")
        let outside = fm.temporaryDirectory.appendingPathComponent("clearway-shred-target-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: outside) }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(repeating: 0x41, count: (1 << 20) + 123).write(to: dir.appendingPathComponent("secret.txt"))
            let sub = dir.appendingPathComponent("nested")
            try fm.createDirectory(at: sub, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: sub.appendingPathComponent("b.txt"))
            // A link to a file outside the folder: the link goes, its target must stay.
            try Data("keep".utf8).write(to: outside)
            try fm.createSymbolicLink(at: sub.appendingPathComponent("link"), withDestinationURL: outside)
            guard dir.path.contains("clearway-shred-check-") else { return f + ["Protection: temp path sanity"] }
            let o = Shredder.shred([dir])
            expect(o.failures.isEmpty, "shred failures: \(o.failures.map { $0.1 })")
            expect(!fm.fileExists(atPath: dir.path), "shredded folder is gone")
            expect(o.filesShredded == 3, "shredded 3 items (got \(o.filesShredded))")
            expect((try? Data(contentsOf: outside)) == Data("keep".utf8), "symlink target untouched")
        } catch {
            f.append("Protection: shred setup failed: \(error.localizedDescription)")
            try? fm.removeItem(at: dir)
        }
        return f
    }
}
