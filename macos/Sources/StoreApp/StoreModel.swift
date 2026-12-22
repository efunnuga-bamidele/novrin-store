import Foundation
import Observation
import StoreCore

/// What the window needs from macOS. Tests pass stand-ins.
struct MacActions: Sendable {
    var open: @MainActor @Sendable (URL) async throws -> Void = { _ in }
    var openLink: @MainActor @Sendable (URL) -> Void = { _ in }
    var confirm: @MainActor @Sendable (_ question: String, _ detail: String, _ button: String) async -> Bool = { _, _, _ in false }
    var openAtLogin: @MainActor @Sendable (Bool) throws -> Void = { _ in }
    /// The new copy is ready; quit so that it can take this one's place.
    var restart: @MainActor @Sendable (_ swap: Swap, _ failed: @escaping @MainActor @Sendable () -> Void) throws -> Void = { _, _ in }
}

enum Busy: Equatable { case stage(Stage), done }

struct Toast: Equatable, Identifiable { let id = UUID(); let text: String; let isError: Bool }

/// The window's state.
@MainActor @Observable final class StoreModel {
    enum Section: String, CaseIterable { case discover, mac, all, installed, settings }
    static let doneHold = Duration.milliseconds(1100)

    let version: String, site: URL
    private let service: StoreService, mac: MacActions, bundle: URL

    private(set) var catalog: Catalog?
    private(set) var problem: String?
    private(set) var installed: [String: Installed] = [:]
    private(set) var busy: [String: Busy] = [:]
    private(set) var isRefreshing = false
    private(set) var isChecking = false
    private(set) var settings = Settings()
    private(set) var toast: Toast?
    var section = Section.discover { didSet { if section != oldValue { detail = nil } } }
    var detail: String?
    var query = ""
    var category: String?
    /// Rises when the search field should take the keyboard. The page that shows it takes the request once.
    private(set) var searchAsked = 0
    @ObservationIgnored private var searchTaken = 0
    func takeSearch() -> Bool { defer { searchTaken = searchAsked }; return searchTaken < searchAsked }

    /// The new copy of the store waits for this one to quit.
    private(set) var isReplacing = false
    /// What the person started, so that quitting can stop it.
    private var jobs: [String: Task<Void, Never>] = [:]
    private var checking: Task<UpdateReport?, Never>?
    private var lastRefresh = Date.distantPast

    init(service: StoreService, mac: MacActions, site: URL, version: String, bundle: URL = Bundle.main.bundleURL) {
        self.service = service; self.mac = mac; self.site = site; self.version = version; self.bundle = bundle
    }

    // MARK: What the pages show

    var storeUpdate: String? {
        guard let new = catalog?.app(Catalog.storeID)?.mac?.version, Version.isNewer(new, than: version) else { return nil }
        return new
    }
    func update(for app: StoreApp) -> String? { StoreService.update(app, installed[app.id]) }
    var updates: [StoreApp] { (catalog?.shelf ?? []).filter { update(for: $0) != nil } }
    var mine: [StoreApp] { (catalog?.shelf ?? []).filter { installed[$0.id] != nil }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    /// The apps of a list page, after the search or the category.
    func apps(in section: Section) -> [StoreApp] {
        guard let catalog else { return [] }
        let all = catalog.search(query).filter { section != .mac || $0.runsHere }
        guard let category, !isSearching, section == .all else { return all }
        return all.filter { $0.category == category }
    }
    var isWorking: Bool { !jobs.isEmpty || busy.values.contains { $0 != .done } }

    // MARK: Loading

    func start() async {
        await service.tidy()
        settings = await service.settings()
        await refresh(asked: true, quietly: true)
    }
    /// Loads the newest list; the page stays where it is. Unasked, at most every 30 seconds.
    func refresh(asked: Bool, quietly: Bool = false) async {
        guard !isRefreshing, asked || Date().timeIntervalSince(lastRefresh) > 30 else { return }
        isRefreshing = true; lastRefresh = Date()
        defer { isRefreshing = false }
        do {
            let fresh = try await service.refresh(), changed = fresh != catalog
            show(fresh)
            await look()
            if asked, !quietly { say(changed ? "The store is up to date again." : "Already up to date.") }
        } catch {
            if catalog == nil { problem = Self.text(error) } else if asked, !quietly { say(Self.text(error), isError: true) }
        }
    }
    func show(_ fresh: Catalog) {
        catalog = fresh; problem = nil
        if let category, !fresh.categories.contains(category) { self.category = nil }
    }
    /// What is installed may have changed outside the store.
    func look() async {
        do { installed = try await service.installed() } catch { say("The list of installed apps couldn't be read: \(Self.text(error))", isError: true) }
    }
    static func text(_ error: any Error) -> String {
        if let error = error as? URLError {
            return switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: "You're offline. Check your connection and try again."
            case .timedOut: "The store took too long to answer. Try again."
            default: "Couldn't reach the store. \(error.localizedDescription)"
            }
        }
        return error.localizedDescription
    }

    // MARK: Going places

    func open(_ app: StoreApp) { detail = app.id }
    func back() { detail = nil }
    func find() {
        if section == .settings || section == .installed { section = .discover }
        detail = nil; searchAsked += 1
    }
    /// `novrin://app/<id>` shows that app.
    func follow(_ link: URL) {
        guard link.scheme == "novrin", link.host() == "app", let id = link.pathComponents.dropFirst().first, !id.isEmpty else { return }
        if section == .settings { section = .discover }
        detail = id
    }

    // MARK: Acting on apps

    func progress(_ id: String, _ stage: Stage?) {
        if let stage { busy[id] = .stage(stage); return }
        // What was started here ends in `install`, with its tick.
        if jobs[id] == nil, busy[id] != .done { busy[id] = nil }
        if jobs[id] == nil { Task { await look() } }
    }
    @discardableResult func install(_ app: StoreApp) -> Task<Void, Never>? {
        guard jobs[app.id] == nil, busy[app.id] == nil || busy[app.id] == .done else { return nil }
        guard jobs[Catalog.storeID] == nil, !isReplacing else { say("Novrin Store is updating itself. Try again in a moment.", isError: true); return nil }
        busy[app.id] = .stage(.starting)
        let job = Task {
            do {
                let outcome = try await service.install(app.id)
                await look()
                switch outcome {
                case .installed: say("\(app.name) is installed. Find it with Spotlight or in Launchpad.")
                case .updated(let version): say("\(app.name) updated to \(version).")
                case .installer(let file):
                    try await mac.open(file)
                    say("\(app.name): the installer has opened. Finish it there.")
                }
                jobs[app.id] = nil; busy[app.id] = .done
                try? await Task.sleep(for: Self.doneHold)
                if busy[app.id] == .done { busy[app.id] = nil }
            } catch {
                await look()
                jobs[app.id] = nil; busy[app.id] = nil
                if !(error is CancellationError) { say(Self.text(error), isError: true) }
            }
        }
        jobs[app.id] = job
        return job
    }
    func updateAll() { for app in updates { install(app) } }
    func launch(_ app: StoreApp) async {
        do { try await mac.open(service.location(of: app.id)) } catch { say(Self.text(error), isError: true); await look() }
    }
    func uninstall(_ app: StoreApp) async {
        guard busy[app.id] == nil, await mac.confirm("Uninstall \(app.name)?", "The app moves to the Trash. Its own settings stay on this Mac.", "Uninstall") else { return }
        do { try await service.uninstall(app.id); say("\(app.name) was moved to the Trash.") } catch { say(Self.text(error), isError: true) }
        await look()
    }
    func openLink(_ url: URL?) { if let url { mac.openLink(url) } }

    // MARK: Updates

    /// Nil when the store could not be reached.
    @discardableResult func check(asked: Bool) async -> UpdateReport? {
        guard !isChecking, jobs[Catalog.storeID] == nil, !isReplacing else { return nil }
        isChecking = true
        defer { isChecking = false; checking = nil }
        let job = Task { await runCheck(asked: asked) }
        checking = job
        return await job.value
    }
    private func runCheck(asked: Bool) async -> UpdateReport? {
        do {
            let report = try await service.checkUpdates(running: version)
            if let fresh = await service.catalog { show(fresh) }
            lastRefresh = Date()
            await look()
            if asked {
                let new = report.waiting.count
                say(!report.updated.isEmpty ? "Updated \(report.updated.map(\.name).formatted())." : new > 0 ? "\(new) update\(new == 1 ? "" : "s") available."
                    : report.store.map { "Novrin Store \($0) is available." } ?? "Everything is up to date.")
            }
            return report
        } catch {
            if asked, !Task.isCancelled { say(Self.text(error), isError: true) }
            return nil
        }
    }
    @discardableResult func updateStore() -> Task<Void, Never>? {
        let id = Catalog.storeID
        guard jobs[id] == nil, !isReplacing else { return nil }
        // The new copy would take the place of this one in the middle of it.
        guard !isWorking else { say("Wait for the other apps to finish first.", isError: true); return nil }
        busy[id] = .stage(.starting)
        let job = Task {
            defer { jobs[id] = nil; busy[id] = nil }
            do {
                guard let swap = try await service.prepareSelfUpdate(running: version, bundle: bundle, bundleID: Bundle(url: bundle)?.bundleIdentifier ?? "org.novrin.store.desktop") else { return say("Novrin Store is up to date.") }
                if Task.isCancelled { swap.discard(); return await service.stay() }
                isReplacing = true
                do { try mac.restart(swap) { [weak self] in self?.stay(swap); self?.say("Novrin Store couldn't restart. Try the update again.", isError: true) } } catch { stay(swap); throw error }
            } catch { if !(error is CancellationError) { say(Self.text(error), isError: true) } }
        }
        jobs[id] = job
        return job
    }
    private func stay(_ swap: Swap) {
        isReplacing = false; swap.discard()
        Task { await service.stay() }
    }
    /// Stops downloads. An app that is being put in place is finished.
    func stop() { jobs.values.forEach { $0.cancel() }; checking?.cancel() }

    // MARK: Settings

    func set(_ change: (inout Settings) -> Void) async {
        let before = settings
        change(&settings)
        do {
            try await service.save(settings)
            if settings.checkAtLogin != before.checkAtLogin { try mac.openAtLogin(settings.checkAtLogin) }
        } catch {
            settings = before
            try? await service.save(before)
            say(Self.text(error), isError: true)
        }
    }

    // MARK: Messages

    func say(_ text: String, isError: Bool = false) {
        let one = Toast(text: text, isError: isError)
        toast = one
        Task { try? await Task.sleep(for: .seconds(isError ? 9 : 4)); if toast?.id == one.id { toast = nil } }
    }
    func dismissToast() { toast = nil }
}
