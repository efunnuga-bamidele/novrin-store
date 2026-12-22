import Foundation
import Testing
@testable import StoreCore

@Suite(.timeLimit(.minutes(1))) struct InstallTests {
    @Test func aZipIsInstalledAndUpdatedWithNothingLeftBehind() async throws {
        let f = try Fixture()
        try await f.use(f.publish("chat", "Novrin Chat", "1.0"))
        #expect(try await f.service.install("chat") == .installed(version: "1.0"))
        let app = f.folder.appending(path: "Novrin Chat.app")
        #expect(f.version(app) == "1.0")
        #expect(f.seen == ["chat starting", "chat downloading(50)", "chat installing", "chat done"])
        try await f.use(f.publish("chat", "Novrin Chat", "1.1"))
        #expect(try await f.service.install("chat") == .updated(version: "1.1"))
        #expect(f.version(app) == "1.1")
        #expect(f.names(f.folder) == ["Novrin Chat.app"])
        #expect(try await f.service.installed()["chat"] == Installed(version: "1.1", app: app, isOurs: true))
    }
    @Test func aDiskImageIsInstalledAndClosedAgain() async throws {
        let f = try Fixture()
        try await f.use(f.publish("chat", "Novrin Chat", "1.0", dmg: true))
        _ = try await f.service.install("chat")
        #expect(f.version(f.folder.appending(path: "Novrin Chat.app")) == "1.0")
        #expect(f.names(f.places.temporary).isEmpty)
    }
    @Test func aWrongChecksumOrNoneInstallsNothing() async throws {
        let f = try Fixture()
        for (sum, text) in [(String(repeating: "0", count: 64), "didn't match"), ("", "no checksum")] {
            try await f.use(f.publish("chat", "Novrin Chat", "1.0", extra: ["sha256": sum]))
            let e = await #expect(throws: StoreError.self) { try await f.service.install("chat") }
            #expect(e?.message.contains(text) == true)
        }
        #expect(f.names(f.folder).isEmpty)
        #expect(try await f.service.installed().isEmpty)
    }
    @Test func anAppForAnotherMacIsRefusedAndTheOldCopyStays() async throws {
        let f = try Fixture()
        try await f.use(f.publish("chat", "Novrin Chat", "1.0"))
        _ = try await f.service.install("chat")
        for (bad, text) in try [(f.publish("chat", "Novrin Chat", "2.0", only: "x86_64"), "is for Intel Macs only"),
                                (f.publish("chat", "Novrin Chat", "2.0", minimum: "15.3"), "needs macOS 15.3 or later")] {
            try await f.use(bad)
            let e = await #expect(throws: StoreError.self) { try await f.service.install("chat") }
            #expect(e?.message.contains(text) == true)
        }
        #expect(f.version(f.folder.appending(path: "Novrin Chat.app")) == "1.0")
        #expect(f.names(f.folder) == ["Novrin Chat.app"])
    }
    @Test func aDownloadWithoutAnAppIsRefused() async throws {
        let f = try Fixture()
        let folder = f.root.appending(path: "made/x")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("hi".utf8).write(to: folder.appending(path: "readme.txt"))
        let zip = f.root.appending(path: "made/x.zip")
        try f.tool("/usr/bin/ditto", "-c", "-k", folder.path, zip.path)
        try await f.use(f.publish("chat", "Novrin Chat", "1.0", file: zip))
        await #expect(throws: StoreError("The download doesn't contain a Mac app.")) { try await f.service.install("chat") }
        #expect(f.names(f.folder).isEmpty)
    }
    @Test func aRunningAppIsNeitherReplacedNorRemoved() async throws {
        let f = try Fixture()
        try await f.use(f.publish("chat", "Novrin Chat", "1.0"))
        _ = try await f.service.install("chat")
        let app = f.folder.appending(path: "Novrin Chat.app")
        try await f.use(f.publish("chat", "Novrin Chat", "1.1"))
        f.run(app.path + "/Contents/MacOS/Main")
        await #expect(throws: StoreError("Quit Novrin Chat first, then update.")) { try await f.service.install("chat") }
        await #expect(throws: StoreError("Quit Novrin Chat first, then uninstall.")) { try await f.service.uninstall("chat", trash: { _ in Issue.record("removed") }) }
        #expect(f.version(app) == "1.0")
        // A path that only starts the same way is another app.
        f.run(app.deletingPathExtension().path + " Helper.app/Contents/MacOS/x")
        #expect(try await f.service.install("chat") == .updated(version: "1.1"))
    }
    @Test func aRenamedAppLeavesNoOldCopy() async throws {
        let f = try Fixture()
        try await f.use(f.publish("chat", "Aevora Chat", "1.0", bundle: "org.novrin.chat"))
        _ = try await f.service.install("chat")
        try await f.use(f.publish("chat", "Novrin Chat", "1.1", bundle: "org.novrin.chat"))
        _ = try await f.service.install("chat")
        #expect(f.names(f.folder) == ["Novrin Chat.app"])
        // Only the letter case changed: on most disks that is the same file, and it must survive.
        try await f.use(f.publish("chat", "Novrin chat", "1.2", bundle: "org.novrin.chat"))
        _ = try await f.service.install("chat")
        #expect(f.names(f.folder).count == 1)
        #expect(f.version(f.folder.appending(path: "Novrin chat.app")) == "1.2")
    }
    @Test func twoAppsNeverShareAFile() async throws {
        let f = try Fixture()
        try await f.use(f.publish("chat", "Novrin Chat", "1.0"), f.publish("chat2", "Novrin chat!", "1.0"))
        _ = try await f.service.install("chat")
        let e = await #expect(throws: StoreError.self) { try await f.service.install("chat2") }
        #expect(e?.message.contains("which Novrin Chat already uses") == true)
    }
    @Test func aStrangersAppOfTheSameNameIsNotReplaced() async throws {
        let f = try Fixture()
        let there = try f.makeApp("Notes", at: f.folder, id: "com.other.notes", version: "9.0")
        try await f.use(f.publish("notes", "Notes", "10.0"))
        #expect(try await f.service.installed().isEmpty)
        let e = await #expect(throws: StoreError.self) { try await f.service.install("notes") }
        #expect(e?.message.contains("Another app is already at") == true)
        #expect(InstalledBundle(there)?.id == "com.other.notes")
        #expect(f.names(f.folder) == ["Notes.app"])
    }
    @Test func aNovrinAppPutInApplicationsByHandIsFoundAndUpdatedInPlace() async throws {
        let f = try Fixture()
        let app = try f.makeApp("Novrin VPN", at: f.applications, id: "org.novrin.vpn.mac", version: "2.0.1")
        try await f.use(f.publish("vpn", "Novrin VPN", "2.1.0", bundle: "org.novrin.vpn.mac"))
        let found = try #require(try await f.service.installed()["vpn"])
        #expect(found == Installed(version: "2.0.1", app: app, isOurs: false))
        await #expect(throws: StoreError.self) { try await f.service.uninstall("vpn", trash: { _ in Issue.record("removed") }) }
        #expect(try await f.service.install("vpn") == .updated(version: "2.1.0"))
        #expect(f.version(app) == "2.1.0")
        #expect(f.names(f.folder).isEmpty, "a second copy was made")
        #expect(f.names(f.applications) == ["Novrin VPN.app"])
        #expect(try await f.service.installed()["vpn"]?.isOurs == true)
    }
    @Test func aRenameNeverReplacesAStrangersApp() async throws {
        let f = try Fixture()
        try await f.use(f.publish("chat", "Aevora Chat", "1.0", bundle: "org.novrin.chat"))
        _ = try await f.service.install("chat")
        let stranger = try f.makeApp("Novrin Chat", at: f.folder, id: "com.other.chat", version: "7")
        try await f.use(f.publish("chat", "Novrin Chat", "1.1", bundle: "org.novrin.chat"))
        await #expect(throws: StoreError.self) { try await f.service.install("chat") }
        // Nor one that can't be read
        try Data("?".utf8).write(to: stranger.appending(path: "Contents/Info.plist"))
        await #expect(throws: StoreError.self) { try await f.service.install("chat") }
        #expect(f.names(f.folder) == ["Aevora Chat.app", "Novrin Chat.app"])
        #expect(try Data(contentsOf: stranger.appending(path: "Contents/Info.plist")) == Data("?".utf8))
    }
    @Test func aRecordAboutAStrangersAppIsForgotten() async throws {
        let f = try Fixture()
        let slack = try f.makeApp("Slack", at: f.applications, id: "com.other.slack", version: "0.1")
        try await f.use(f.publish("chat", "Novrin Chat", "1.0"))
        try f.places.support.write(JSONEncoder().encode(["chat": Record(version: "0.1", kind: "macapp", exec: slack.path)]), to: "installed.json")
        await #expect(throws: StoreError.self) { try await f.service.uninstall("chat", trash: { _ in Issue.record("removed") }) }
        try f.places.support.write(JSONEncoder().encode(["chat": Record(version: "0.1", kind: "macapp", exec: slack.path)]), to: "installed.json")
        _ = try await f.service.install("chat")
        #expect(f.version(slack) == "0.1")
        // The store's own copy was swapped for another app by hand.
        let mine = f.folder.appending(path: "Novrin Chat.app")
        try FileManager.default.removeItem(at: mine)
        try f.makeApp("Novrin Chat", at: f.folder, id: "org.novrin.other", version: "0.1")
        await #expect(throws: StoreError.self) { try await f.service.uninstall("chat", trash: { _ in Issue.record("removed") }) }
        await #expect(throws: StoreError.self) { try await f.service.install("chat") }
        #expect(InstalledBundle(mine)?.id == "org.novrin.other")
    }
    @Test func anotherNovrinAppPutThereByHandStays() async throws {
        let f = try Fixture()
        let other = try f.makeApp("Novrin Chat", at: f.applications, id: "org.novrin.other", version: "0.1")
        try await f.use(f.publish("chat", "Novrin Chat", "1.0"))
        await #expect(throws: StoreError.self) { try await f.service.install("chat") }
        #expect(InstalledBundle(other)?.id == "org.novrin.other" && f.names(f.applications) == ["Novrin Chat.app"])
    }
    @Test func anAppOfTheStoreMayChangeItsID() async throws {
        let f = try Fixture()
        try await f.use(f.publish("chat", "Novrin Chat", "1.0"))
        _ = try await f.service.install("chat")
        try await f.use(f.publish("chat", "Novrin Chat", "1.1", bundle: "org.novrin.chat.mac"))
        #expect(try await f.service.install("chat") == .updated(version: "1.1"))
        #expect(InstalledBundle(f.folder.appending(path: "Novrin Chat.app"))?.id == "org.novrin.chat.mac")
    }
    @Test func tidyingLeavesNewWorkAndLinksAlone() async throws {
        let f = try Fixture(), files = FileManager.default, temporary = f.places.temporary
        let old = temporary.appending(path: "image-\(UUID().uuidString)"), link = temporary.appending(path: "image-\(UUID().uuidString)")
        let new = [temporary.appending(path: "download-\(UUID().uuidString)"), f.applications.appending(path: ".novrin-staging-\(UUID().uuidString)")]
        try files.createDirectory(at: old, withIntermediateDirectories: true)
        try files.createDirectory(at: f.applications, withIntermediateDirectories: true)
        try files.createSymbolicLink(at: link, withDestinationURL: f.applications)
        await f.service.tidy { image in
            #expect(image.lastPathComponent == old.lastPathComponent)
            for folder in new { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        }
        #expect(!files.fileExists(atPath: old.path) && new.allSatisfy { files.fileExists(atPath: $0.path) })
    }
    @Test func anAppOpenedDuringTheDownloadStays() async throws {
        let f = try Fixture()
        try await f.use(f.publish("chat", "Aevora Chat", "1.0", bundle: "org.novrin.chat"))
        _ = try await f.service.install("chat")
        try await f.use(f.publish("chat", "Novrin Chat", "1.1", bundle: "org.novrin.chat"))
        f.meanwhile = { f.run(f.folder.path + "/Aevora Chat.app/Contents/MacOS/Main") }
        await #expect(throws: StoreError("Quit Novrin Chat first, then update.")) { try await f.service.install("chat") }
        #expect(f.names(f.folder) == ["Aevora Chat.app"])
    }
    @Test func leftoversOfACutOffInstallAreCleared() async throws {
        let f = try Fixture(), files = FileManager.default, id = UUID().uuidString
        for path in [".novrin-staging-\(id)/X.app", ".novrin-staging-\(UUID().uuidString)/old.app", ".novrin-staging-notes"] {
            try files.createDirectory(at: f.applications.appending(path: path), withIntermediateDirectories: true)
        }
        let mount = f.places.temporary.appending(path: "image-\(id)")
        for folder in [mount, f.places.temporary.appending(path: "download-\(id)/x")] { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
        _ = try f.publish("chat", "Novrin Chat", "1.0", dmg: true)
        let image = try #require(f.names(f.root.appending(path: "made")).first { $0.hasSuffix(".dmg") })
        try await MacApps.attach(f.root.appending(path: "made/\(image)"), at: mount)
        #expect(f.names(mount).contains("Novrin Chat.app"))
        await f.service.tidy()
        #expect(f.names(f.places.temporary).isEmpty)
        #expect(f.names(f.applications).count == 2 && !f.names(f.applications).contains(".novrin-staging-\(id)"))
    }
    @Test func aDiskLeftAttachedWithoutItsVolumeIsEjected() async throws {
        let f = try Fixture(), folder = f.places.temporary.appending(path: "download-\(UUID().uuidString)")
        _ = try f.publish("chat", "Novrin Chat", "1.0", dmg: true)
        let image = try #require(f.names(f.root.appending(path: "made")).first { $0.hasSuffix(".dmg") })
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: f.root.appending(path: "made/\(image)"), to: folder.appending(path: image))
        // On a busy Mac macOS sometimes refuses the first time.
        for _ in 0..<5 where await MacApps.disks(from: folder).isEmpty { try? f.tool("/usr/bin/hdiutil", "attach", "-nomount", "-readonly", folder.appending(path: image).path) }
        let disks = await MacApps.disks(from: folder)
        #expect(disks.count == 1)
        await f.service.tidy()
        // The file is gone with its folder; the disk must be too.
        #expect(disks.allSatisfy { !FileManager.default.fileExists(atPath: $0) } && !FileManager.default.fileExists(atPath: folder.path))
    }
    @Test func uninstallMovesTheAppToTheTrash() async throws {
        let f = try Fixture(), trash = f.root.appending(path: "trash.app")
        try await f.use(f.publish("chat", "Novrin Chat", "1.0"))
        _ = try await f.service.install("chat")
        try await f.service.uninstall("chat", trash: { try FileManager.default.moveItem(at: $0, to: trash) })
        #expect(f.version(trash) == "1.0")
        #expect(try await f.service.installed().isEmpty)
        // When the Trash refuses, the app stays known.
        _ = try await f.service.install("chat")
        await #expect(throws: StoreError.self) { try await f.service.uninstall("chat", trash: { _ in throw CocoaError(.fileWriteNoPermission) }) }
        #expect(try await f.service.installed()["chat"]?.isOurs == true)
    }
    @Test func aRecordPointingElsewhereIsNeverTouched() async throws {
        let f = try Fixture()
        try await f.use(f.publish("chat", "Novrin Chat", "1.0"))
        let outside = try f.makeApp("Precious", at: f.home.appending(path: "Documents"), id: "org.novrin.chat", version: "0.1")
        for path in [outside.path, f.folder.path + "/../../Documents/Precious.app"] {
            try f.places.support.write(JSONEncoder().encode(["chat": Record(version: "0.1", kind: "macapp", exec: path)]), to: "installed.json")
            #expect(try await f.service.installed().isEmpty)
            await #expect(throws: StoreError.self) { try await f.service.uninstall("chat", trash: { _ in Issue.record("removed") }) }
        }
        #expect(f.version(outside) == "0.1")
    }
    @Test func theElectronStoresRecordsAndSettingsAreRead() async throws {
        let f = try Fixture()
        let app = try f.makeApp("Novrin Launch", at: f.folder, id: "org.novrin.launch", version: "0.1.0")
        let old = """
        {"launch": {"version": "0.1.0", "kind": "macapp", "exec": "\(app.path)", "files": ["\(app.path)"], "sha256": "ab", "fileName": "a.dmg", "installedAt": "2026-12-21T10:00:00.123Z"},
         "gone": {"version": "1", "kind": "macapp", "exec": "\(f.folder.path)/Gone.app", "files": []},
         "pkg": {"version": "3", "kind": "installer", "exec": null, "files": []}}
        """
        try f.places.support.write(Data(old.utf8), to: "installed.json")
        try f.places.support.write(Data(#"{"autoUpdate": false}"#.utf8), to: "settings.json")
        let all = try await f.service.installed()
        #expect(all == ["launch": Installed(version: "0.1.0", app: app, isOurs: true), "pkg": Installed(version: "3", app: nil, isOurs: false)])
        let s = await f.service.settings()
        #expect(!s.autoUpdate && s.checkAtLogin)
    }
    @Test func anInstallerIsKeptForThePersonToOpen() async throws {
        let f = try Fixture(), file = f.root.appending(path: "made/Setup-1.0.pkg")
        try Data("pkg".utf8).write(to: file)
        try await f.use(f.publish("tool", "Tool", "1.0", file: file))
        let kept = f.places.downloads.appending(path: "Setup-1.0.pkg")
        #expect(try await f.service.install("tool") == .installer(kept))
        #expect(try Data(contentsOf: kept) == Data("pkg".utf8))
        #expect(try await f.service.installed()["tool"] == Installed(version: "1.0", app: nil, isOurs: false))
    }
    @Test func anAppWithAGuideOrWithoutAMacBuildIsNotInstalled() async throws {
        let f = try Fixture()
        try await f.use(f.publish("a", "A", "1.0", extra: ["installGuide": "https://x.example/guide"]), ["id": "b", "name": "B", "releases": ["android": ["versionName": "1"]]])
        await #expect(throws: StoreError.self) { try await f.service.install("a") }
        await #expect(throws: StoreError("B isn't available for Mac.")) { try await f.service.install("b") }
        await #expect(throws: StoreError.self) { try await f.service.install("nope") }
    }
    @Test func aFileNameCannotLeaveItsFolderAndOnlyHttpsIsLoaded() async throws {
        let f = try Fixture()
        try await f.use(f.publish("a", "../../Evil", "1.0", extra: ["url": "file:///etc/hosts"]))
        await #expect(throws: StoreError.self) { try await f.service.install("a") }
        #expect(MacApps.fileName("../../Evil") == "....Evil.app")
        #expect(MacApps.fileName("..") == "App.app")
        #expect(MacApps.fileName("Café: Größe/1") == "Caf Gre1.app")
        #expect(MacApps.fileName(" Novrin Memory Guard ") == "Novrin Memory Guard.app")
    }
}

@Suite(.timeLimit(.minutes(1))) struct UpdateTests {
    @Test func updatesInstallWhatTheStoreOwnsAndReportTheRest() async throws {
        let f = try Fixture()
        _ = try f.makeApp("Byhand", at: f.applications, id: "org.novrin.byhand", version: "1.0")
        try await f.use(f.publish("ours", "Ours", "1.0"), f.publish("busy", "Busy", "1.0"))
        _ = try await f.service.install("ours"); _ = try await f.service.install("busy")
        f.run(f.folder.path + "/Busy.app/Contents/MacOS/Main")
        let catalog = try JSONSerialization.data(withJSONObject: ["apps": [f.publish("ours", "Ours", "1.1"), f.publish("busy", "Busy", "1.1"), f.publish("byhand", "Byhand", "1.1"),
                                                                          f.publish("novrin-store", "Novrin Store", "9.0")]])
        let report = try await f.service.update(from: catalog, running: "1.0.8")
        #expect(report.updated.map(\.id) == ["ours"])
        #expect(report.waiting.map(\.id) == ["byhand"])
        #expect(report.store == "9.0")
        #expect(f.version(f.folder.appending(path: "Busy.app")) == "1.0")
        #expect(f.version(f.applications.appending(path: "Byhand.app")) == "1.0")

        // Switched off, nothing is installed by itself.
        var s = await f.service.settings(); s.autoUpdate = false
        try await f.service.save(s)
        f.run(nil)
        let second = try await f.service.update(from: catalog, running: "9.0")
        #expect(second.updated.isEmpty && second.waiting.map(\.id) == ["busy", "byhand"] && second.store == nil)
    }
    @Test func whatIsRemovedDuringACheckStaysRemoved() async throws {
        let f = try Fixture(), trash = f.root.appending(path: "gone.app")
        try await f.use(f.publish("a", "A", "1.0"), f.publish("b", "B", "1.0"))
        _ = try await f.service.install("a"); _ = try await f.service.install("b")
        f.meanwhile = { try await f.service.uninstall("b", trash: { try FileManager.default.moveItem(at: $0, to: trash) }) }
        let report = try await f.service.update(from: JSONSerialization.data(withJSONObject: ["apps": [f.publish("a", "A", "1.1"), f.publish("b", "B", "1.1")]]), running: "1.0")
        #expect(report.updated.map(\.id) == ["a"] && report.waiting.isEmpty)
        #expect(f.names(f.folder) == ["A.app"])
    }
    @Test func whatIsMovedAwayDuringItsOwnUpdateStaysAway() async throws {
        let f = try Fixture(), app = f.folder.appending(path: "A.app"), trash = f.root.appending(path: "gone.app")
        try await f.use(f.publish("a", "A", "1.0"))
        _ = try await f.service.install("a")
        f.meanwhile = { try FileManager.default.moveItem(at: app, to: trash) }
        let report = try await f.service.update(from: JSONSerialization.data(withJSONObject: ["apps": [f.publish("a", "A", "1.1")]]), running: "1.0")
        #expect(report.updated.isEmpty && report.waiting.isEmpty && f.names(f.folder).isEmpty)
    }
    @Test func afterAFailedRestartEverythingWorksAgain() async throws {
        let f = try Fixture()
        let store = try f.makeApp("Novrin Store", at: f.applications, id: "org.novrin.store.desktop", version: "1.0")
        let list = try JSONSerialization.data(withJSONObject: ["apps": [f.publish("novrin-store", "Novrin Store", "2.0", bundle: "org.novrin.store.desktop"), f.publish("chat", "Novrin Chat", "1.0")]])
        let swap = try #require(await f.service.prepareSelfUpdate(from: list, running: "1.0", bundle: store, bundleID: "org.novrin.store.desktop"))
        await #expect(throws: StoreError.self) { try await f.service.install("chat") }
        swap.discard(); await f.service.stay()
        #expect(try await f.service.install("chat") == .installed(version: "1.0"))
        #expect(f.names(f.applications) == ["Novrin Store.app"] && f.version(store) == "1.0")
    }
    @Test func theStoreOnlyReplacesItselfWithItself() async throws {
        let f = try Fixture()
        let me = try f.makeApp("Novrin Store", at: f.applications, id: "org.novrin.store.desktop", version: "1.0")
        func prepare(_ entry: [String: Any], at bundle: URL? = nil) async throws -> Swap? {
            try await f.service.prepareSelfUpdate(from: JSONSerialization.data(withJSONObject: ["apps": [entry]]), running: "1.0", bundle: bundle ?? me, bundleID: "org.novrin.store.desktop")
        }
        await #expect(throws: StoreError.self) { try await prepare(f.publish("novrin-store", "Novrin Store", "1.1", bundle: "org.evil")) }
        #expect(f.names(f.applications) == ["Novrin Store.app"])
        #expect(try await prepare(f.publish("novrin-store", "Novrin Store", "1.0", bundle: "org.novrin.store.desktop")) == nil)
        await #expect(throws: StoreError.self) { try await prepare(f.publish("novrin-store", "Novrin Store", "1.1", bundle: "org.novrin.store.desktop"), at: URL(filePath: "/Volumes/Novrin Store/Novrin Store.app")) }

        let swap = try #require(try await prepare(f.publish("novrin-store", "Novrin Store", "1.1", bundle: "org.novrin.store.desktop")))
        // The new copy waits for this one to quit: nothing may begin now.
        try await f.use(f.publish("chat", "Novrin Chat", "1.0"))
        await #expect(throws: StoreError.self) { try await f.service.install("chat") }
        let running = Process()
        running.executableURL = URL(filePath: "/bin/sleep"); running.arguments = ["1"]
        try running.run()
        let opener = f.root.appending(path: "opener"), said = f.root.appending(path: "opened")
        try Data("#!/bin/sh\necho \"$@\" > '\(said.path)'\n".utf8).write(to: opener)
        chmod(opener.path, 0o755)
        let swapper = try swap.schedule(after: running.processIdentifier, opener: opener.path)
        try await Task.sleep(for: .milliseconds(400))
        #expect(f.version(me) == "1.0", "swapped while the old copy was still running")
        while running.isRunning || swapper.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        #expect(f.version(me) == "1.1")
        #expect(f.names(f.applications) == ["Novrin Store.app"])
        #expect(try String(contentsOf: said, encoding: .utf8) == me.path + "\n")
    }
}

@Suite(.timeLimit(.minutes(1))) struct CatalogTests {
    @Test func versionsCompareByTheirNumbers() {
        #expect(Version.isNewer("1.10", than: "1.9"))
        #expect(!Version.isNewer("1.2.0", than: "1.2"))
        #expect(!Version.isNewer("1.0.8", than: "1.1.0"))
        #expect(Version.isNewer("2026.12.05-2038", than: "2026.12.05-2037"))
        #expect(Version.isNewer("beta", than: "alpha") && !Version.isNewer("", than: "1") && !Version.isNewer("beta", than: "beta"))
        #expect(Version.isNewer("99999999999999999999999.1", than: "2"))
    }
    @Test func aBadListingDoesNotEmptyTheStore() throws {
        let text = """
        {"schema": 1, "generatedAt": "2026-12-22T08:20:00Z", "apps": [
          {"id": "a", "name": "Alpha", "category": "Games", "featured": "yes", "updatedAt": "2026-12-22T08:19:51Z", "releases": {"macos": {"fileName": "a.DMG", "size": 5}, "beos": {}, "web": 7}},
          {"id": "broken"}, 4, {"id": "a", "name": "Twice"},
          {"id": "novrin-store", "name": "Novrin Store", "releases": {}},
          {"id": "b", "name": "Écho", "tagline": "Voice notes", "updatedAt": "2026-12-23T08:19:51Z"}]}
        """
        let c = try JSONDecoder().decode(Catalog.self, from: Data(text.utf8))
        #expect(c.apps.map(\.id) == ["a", "novrin-store", "b"])
        #expect(c.app("a")?.platforms == [.macos] && c.app("a")?.mac?.kind == .macapp)
        #expect(c.shelf.map(\.id) == ["a", "b"] && c.recent.map(\.id) == ["b", "a"] && c.categories == ["Games"])
        #expect(c.search("echo notes").map(\.id) == ["b"] && c.search("  ").count == 2 && c.search("zzz").isEmpty)
        #expect(c.app("a")?.updated != nil)
    }
    @Test func onlyWebAddressesAreLinks() {
        #expect(Web.link("https://a.example/x") != nil)
        for bad in ["javascript:alert(1)", "file:///etc/hosts", "http://a.example", "https://", "x-apple.systempreferences:x", ""] { #expect(Web.link(bad) == nil, "\(bad)") }
        #expect(Web.link("icons/a.png?v=1", base: URL(string: "https://s.example/store/"))?.absoluteString == "https://s.example/store/icons/a.png?v=1")
        #expect(Web.link("file:///etc/hosts", base: URL(string: "https://s.example/store/")) == nil)
    }
}
