import AppKit
import NovrinKit
import NovrinUI
import StoreCore
import SwiftUI

/// Starts the app: the window, the update checks and the live system calls.
@MainActor public enum Host {
    private static var app: AppHost?
    public static func run() {
        let launch = Launch()
        guard let lock = InstanceLock(launch.places.support) else {
            // Another copy is running: it shows its window, and this one goes.
            DistributedNotificationCenter.default().postNotificationName(InstanceLock.show, object: launch.places.support.url.path, userInfo: nil, deliverImmediately: true)
            return
        }
        let host = AppHost(launch, lock)
        app = host // NSApplication does not keep its delegate
        NSApplication.shared.delegate = host
        NSApp.setActivationPolicy(.regular)
        NSApplication.shared.run()
    }
}

@MainActor final class AppHost: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let launch: Launch, lock: InstanceLock
    private(set) var window: NSWindow?
    private(set) var model: StoreModel!
    private var notices: Notices?
    private var jobs: [Task<Void, Never>] = []
    private var isStarted = false, link: URL?
    #if DEBUG
    private var driver: Driver?
    #endif

    init(_ launch: Launch, _ lock: InstanceLock) {
        self.launch = launch; self.lock = lock
        super.init()
        let (stages, note) = AsyncStream.makeStream(of: (String, Stage?).self) // keeps their order
        let service = StoreService(places: launch.places, site: launch.site, watch: { note.yield(($0, $1)) })
        let mac = MacActions(
            open: { url in
                let how = NSWorkspace.OpenConfiguration()
                if url.pathExtension == "app" { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: how) } else { _ = try await NSWorkspace.shared.open(url, configuration: how) }
            },
            openLink: { NSWorkspace.shared.open($0) },
            confirm: { [weak self] in await Ask.confirm($0, $1, $2, on: self?.window) },
            openAtLogin: { on in
                guard !launch.isTrial else { return }
                if on { if !LoginItem.isOn, !LoginItem.needsApproval { try LoginItem.set(true) } } else if LoginItem.isOn || LoginItem.needsApproval { try LoginItem.set(false) }
            },
            restart: { [weak self] swap, failed in
                // An open question would keep the app from quitting. Its answer becomes Cancel.
                if let window = self?.window, let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
                let swapper = try swap.schedule(after: getpid())
                RunLoop.main.perform(inModes: [.common]) {
                    MainActor.assumeIsolated {
                        NSApp.terminate(nil)
                        swapper.terminate(); failed() // still here
                    }
                }
            })
        model = StoreModel(service: service, mac: mac, site: launch.site, version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0")
        // Never cancelled: quitting waits for its last word.
        Task { [weak self] in for await (id, stage) in stages { self?.model.progress(id, stage) } }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let atLogin = Launch.wasAtLogin(NSAppleEventManager.shared().currentAppleEvent) || CommandLine.arguments.contains("--background")
        NSApp.mainMenu = MainMenu.make(app: "Novrin Store", extra: menus())
        if !launch.isTrial { notices = Notices { [weak self] in self?.show(); self?.model.section = .installed } }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(showAgain), name: InstanceLock.show, object: launch.places.support.url.path, suspensionBehavior: .deliverImmediately)
        isStarted = true
        if atLogin, link == nil { NSApp.setActivationPolicy(.accessory) } else { show() }
        jobs.append(Task { [weak self] in await self?.work(inBackground: atLogin) })
        #if DEBUG
        if launch.isTrial { driver = Driver(self, launch.places.support.url.path) }
        #endif
    }
    private func work(inBackground: Bool) async {
        await model.start()
        if let link { self.link = nil; follow(link) }
        if !launch.isTrial, model.settings.checkAtLogin, Bundle.main.bundlePath.contains("/Applications/"), !LoginItem.isOn, !LoginItem.needsApproval { try? LoginItem.set(true) }
        if !inBackground { try? await Task.sleep(for: .seconds(5)) }
        while !Task.isCancelled {
            if let report = await model.check(asked: false), !(NSApp.isActive && window?.isVisible == true) { Task { await notices?.show(report) } }
            if window == nil {
                // Opened at login: its work is done. A notice that was clicked opens it again.
                try? await Task.sleep(for: .seconds(15))
                if window == nil, !model.isWorking { return quit() }
            }
            for _ in 0..<72 where !Task.isCancelled { // six hours, with a look at the list every five minutes
                try? await Task.sleep(for: .seconds(300), tolerance: .seconds(20))
                if window != nil { await model.refresh(asked: false) }
            }
        }
    }

    // MARK: Links, the Dock and quitting

    /// Not straight from a task: quitting waits for work that needs the main queue, and the task would be holding it.
    func quit() { RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { NSApp.terminate(nil) } } }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.last(where: { $0.scheme == "novrin" }) else { return }
        guard isStarted else { return link = url }
        show(); follow(url)
    }
    private func follow(_ url: URL) { model.follow(url) }
    func applicationDidBecomeActive(_ notification: Notification) { if isStarted, window != nil { Task { await model.refresh(asked: false); await model.look() } } }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { show(); return false }
    @objc private func showAgain() { show() }

    /// Downloads stop. An app that is being put in place is finished first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.isWorking || model.isChecking else { return .terminateNow }
        // Asked by the store itself, for its own update
        if model.isReplacing { return .terminateNow }
        model.stop(); jobs.forEach { $0.cancel() }
        Task {
            while model.isWorking || model.isChecking { try? await Task.sleep(for: .milliseconds(100)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: The window

    func show() {
        NSApp.setActivationPolicy(.regular)
        let window = window ?? makeWindow()
        self.window = window
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        if !launch.isTrial { NSApp.activate() }
    }
    private func makeWindow() -> NSWindow {
        let window = AppWindow.make(title: "Novrin Store", content: RootView(model: model))
        window.isRestorable = false; window.tabbingMode = .disallowed
        window.delegate = self
        return window
    }
    /// Without a window the app quits, once what it is installing is done.
    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil; window?.delegate = nil; window = nil
        jobs.append(Task {
            while model.isWorking { try? await Task.sleep(for: .milliseconds(300)) }
            if window == nil { quit() }
        })
    }

    private func menus() -> [NSMenuItem] {
        let store = NSMenu(title: "Store")
        for (title, action, key) in [("Find", #selector(find), "f"), ("Refresh", #selector(refresh), "r"), ("Back", #selector(back), "["), ("Check for Updates", #selector(check), "u")] {
            store.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }
        store.addItem(.separator())
        for (n, section) in StoreModel.Section.allCases.enumerated() {
            let item = store.addItem(withTitle: section.title, action: #selector(go), keyEquivalent: section == .settings ? "," : String(n + 1))
            item.target = self; item.tag = n
        }
        let holder = NSMenuItem()
        holder.submenu = store
        return [holder]
    }
    @objc private func find() { show(); model.find() }
    @objc private func refresh() { Task { await model.refresh(asked: true) } }
    @objc private func back() { model.back() }
    @objc private func check() { Task { await model.check(asked: true) } }
    @objc private func go(_ item: NSMenuItem) { show(); model.section = StoreModel.Section.allCases[item.tag]; model.detail = nil }
}
