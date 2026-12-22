import CryptoKit
import Foundation
import NovrinKit
import Testing
@testable import StoreApp
@testable import StoreCore

@MainActor private final class Desk {
    let root = URL(filePath: String(cString: realpath(FileManager.default.temporaryDirectory.path, nil))).appending(path: "store-model-\(UUID().uuidString)")
    var opened: [URL] = [], links: [URL] = [], questions: [String] = [], login: [Bool] = [], answer = true, loginFails = false
    let service: StoreService
    private(set) var model: StoreModel!

    /// `hold`: the download waits until it is stopped.
    init(hold: Bool = false) throws {
        let made = root.appending(path: "made"), app = made.appending(path: "Novrin Chat.app/Contents")
        try FileManager.default.createDirectory(at: app.appending(path: "MacOS"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: app.appending(path: "MacOS/Main"))
        let info: [String: Any] = ["CFBundleIdentifier": "org.novrin.chat", "CFBundleExecutable": "Main", "CFBundleShortVersionString": "1.0"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appending(path: "Info.plist"))
        let zip = root.appending(path: "chat.zip"), pack = Process(), ended = DispatchSemaphore(value: 0)
        pack.executableURL = URL(filePath: "/usr/bin/ditto"); pack.arguments = ["-c", "-k", made.path, zip.path]
        pack.terminationHandler = { _ in ended.signal() }
        try pack.run(); ended.wait()
        service = StoreService(places: Places(home: root, applications: root.appending(path: "System"), support: AppFolder(url: root.appending(path: "support")), temporary: root.appending(path: "temporary")),
                               machine: Machine(running: { [] }, isAppleSilicon: true, system: .init(majorVersion: 15, minorVersion: 0, patchVersion: 0)),
                               site: URL(string: "https://store.example/")!, fetch: { _, file, _, _ in
            if hold { try await Task.sleep(for: .seconds(60)) }
            try FileManager.default.copyItem(at: zip, to: file)
        })
        sum = try SHA256.hash(data: Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
        model = StoreModel(service: service, mac: MacActions(open: { [weak self] in self?.opened.append($0) }, openLink: { [weak self] in self?.links.append($0) },
            confirm: { [weak self] q, _, _ in self?.questions.append(q); return self?.answer ?? false },
            openAtLogin: { [weak self] in if self?.loginFails == true { throw StoreError("no") }; self?.login.append($0) }), site: URL(string: "https://store.example/")!, version: "1.1.0")
    }
    deinit { try? FileManager.default.removeItem(at: root) }
    private let sum: String
    func load(_ version: String = "1.0") async throws -> StoreApp {
        let text = #"{"apps": [{"id": "chat", "name": "Novrin Chat", "category": "Talk", "releases": {"macos": {"fileName": "chat.zip", "url": "https://f.example/chat.zip", "versionName": "\#(version)", "sha256": "\#(sum)"}}}, {"id": "game", "name": "Game", "category": "Games", "releases": {"android": {}}}, {"id": "novrin-store", "name": "Novrin Store", "releases": {"macos": {"versionName": "1.0.8"}}}]}"#
        try await service.use(Data(text.utf8))
        model.show(await service.catalog!)
        await model.look()
        return model.catalog!.app("chat")!
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct ModelTests {
    @Test func installOpenUninstall() async throws {
        let d = try Desk(), app = try await d.load(), m = d.model!
        #expect(m.storeUpdate == nil, "an older store in the catalog is no update")
        let job = try #require(m.install(app))
        #expect(m.busy["chat"] == .stage(.starting) && m.isWorking)
        #expect(m.install(app) == nil, "started twice")
        await job.value
        #expect(m.busy.isEmpty && !m.isWorking && m.mine.map(\.id) == ["chat"])
        await m.launch(app)
        #expect(d.opened.map(\.lastPathComponent) == ["Novrin Chat.app"])
        d.answer = false
        await m.uninstall(app)
        #expect(d.questions == ["Uninstall Novrin Chat?"] && m.installed["chat"] != nil, "removed after Cancel")
        let newer = try await d.load("1.1")
        #expect(m.updates.map(\.id) == ["chat"] && m.update(for: newer) == "1.1")
    }
    @Test func stoppingEndsADownloadQuietly() async throws {
        let d = try Desk(hold: true), app = try await d.load(), m = d.model!
        let job = try #require(m.install(app))
        try await Task.sleep(for: .milliseconds(100))
        m.stop()
        await job.value
        #expect(!m.isWorking && m.toast == nil && m.installed.isEmpty)
        #expect(m.updateStore() != nil)
    }
    @Test func theStoreDoesNotReplaceItselfWhileInstalling() async throws {
        let d = try Desk(hold: true), app = try await d.load(), m = d.model!
        let job = try #require(m.install(app))
        #expect(m.updateStore() == nil && m.toast?.isError == true)
        m.stop(); await job.value
        // And the other way round
        let update = try #require(m.updateStore())
        #expect(m.install(app) == nil && m.busy["chat"] == nil && m.toast?.isError == true)
        #expect(await m.check(asked: false) == nil)
        m.stop(); await update.value
    }
    @Test func listsAndLinks() async throws {
        let d = try Desk(); _ = try await d.load(); let m = d.model!
        #expect(m.apps(in: .all).map(\.id) == ["chat", "game"] && m.apps(in: .mac).map(\.id) == ["chat"])
        m.category = "Games"
        #expect(m.apps(in: .all).map(\.id) == ["game"] && m.apps(in: .mac).map(\.id) == ["chat"])
        m.query = "chat"
        #expect(m.apps(in: .all).map(\.id) == ["chat"], "a search looks in every category")
        m.follow(URL(string: "novrin://app/chat/")!)
        #expect(m.detail == "chat")
        m.section = .all
        #expect(m.detail == nil)
        for bad in ["novrin://other/chat", "https://app/chat", "novrin://app/"] { m.follow(URL(string: bad)!) }
        #expect(m.detail == nil)
    }
    @Test func aSettingThatCouldNotBeAppliedGoesBack() async throws {
        let d = try Desk(), m = d.model!
        await m.set { $0.autoUpdate = false }
        #expect(d.login.isEmpty && !m.settings.autoUpdate)
        await m.set { $0.checkAtLogin = false }
        #expect(d.login == [false])
        d.loginFails = true
        await m.set { $0.checkAtLogin = true }
        let kept = await d.service.settings()
        #expect(!m.settings.checkAtLogin && !kept.checkAtLogin && !kept.autoUpdate && m.toast?.isError == true)
    }
}
